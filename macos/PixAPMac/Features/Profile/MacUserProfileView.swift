import AppKit
import PixAPCore
import SwiftUI

/// Fixed 4-tab switcher for Artist Profile (`插画 / 漫画 / 小说 / 收藏`).
// 用户决策：画师主页主切换固定四栏「插画 / 漫画 / 小说 / 收藏」，收藏分栏保留「公开 / 私密」切换，详情放作者信息卡内小字入口，右上角三点菜单「分享」居首位，空态统一「这里什么也没有喵」。
enum MacUserProfileTab: String, CaseIterable, Identifiable, Hashable {
    case illust, manga, novel, bookmarks
    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust: return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .bookmarks: return PixAPL10n.text("bookmark", language: language, fallback: "收藏")
        }
    }
}

/// Pure native macOS 26 Artist Profile view 1:1 faithful to iOS `ProfileHeaderCell`:
/// centered `720pt` column, crisp unblurred `172pt` rounded banner, `78pt` cutout avatar,
/// clickable `关注 N ›` stat, 1-line bio + `详情 ›` sheet with AI bio translation,
/// single-layer Liquid Glass 4-tab switcher, and scrollable works/novels/bookmarks feeds.
struct MacUserProfileView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator

    let userId: Int
    let initialName: String?
    let entrySourceMode: SubscriptionListMode?

    @State private var detail: PixivUserDetailResponse?; @State private var isLoadingDetail = false
    @State private var isFollowed = false; @State private var isUpdatingFollow = false
    @State private var showDetailSheet = false
    @State private var selectedTab: MacUserProfileTab = .illust
    @State private var bookmarkRestrict: MacPublicPrivateScope = .publicOnly

    @State private var illusts: [PixivIllust] = []; @State private var illustNextURL: String?; @State private var illustLoaded = false
    @State private var mangas: [PixivIllust] = []; @State private var mangaNextURL: String?; @State private var mangaLoaded = false
    @State private var novels: [PixivNovel] = []; @State private var novelNextURL: String?; @State private var novelLoaded = false
    @State private var bookmarks: [PixivIllust] = []; @State private var bookmarkNextURL: String?; @State private var bookmarkLoaded = false

    @State private var isLoadingTab = false; @State private var isLoadingMoreTab = false
    @State private var tabError: String?; @State private var tabGen: UInt64 = 0; @State private var tabTask: Task<Void, Never>?

    init(userId: Int, initialName: String? = nil, entrySourceMode: SubscriptionListMode? = nil) {
        self.userId = userId; self.initialName = initialName; self.entrySourceMode = entrySourceMode
    }

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }

    private var isMe: Bool {
        guard let raw = appState.activeAccount?.userId, let activeId = Int(raw), activeId > 0 else { return false }
        return activeId == userId
    }

    private var displayName: String {
        if let name = detail?.user.name, !name.isEmpty { return name }
        if let initialName, !initialName.isEmpty { return initialName }
        return "#\(userId)"
    }

    private var collapsedBioPreview: String {
        if let raw = detail?.user.comment, !raw.isEmpty {
            let collapsed = raw.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            if !collapsed.isEmpty { return collapsed }
        }
        let acct = (detail?.user.account.isEmpty == false) ? "@\(detail!.user.account)" : nil
        let region = detail?.profile.region?.trimmingCharacters(in: .whitespacesAndNewlines)
        return [acct, (region?.isEmpty == false ? region : nil)].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            activeTabBody
        }
        .navigationTitle(displayName)
        .sheet(isPresented: $showDetailSheet) {
            if let detail { MacArtistDetailSheet(detail: detail, language: lang) { appState.showToast($0) } }
        }
        .onAppear {
            if !isMe && bookmarkRestrict == .privateOnly { bookmarkRestrict = .publicOnly }
            loadUserDetail(); loadTabIfNeeded(selectedTab)
        }
        .onDisappear { tabTask?.cancel() }
        .onChange(of: selectedTab) { _, nextTab in loadTabIfNeeded(nextTab) }
        .onChange(of: appState.refreshRevision) { _, _ in loadUserDetail(); fetchTab(selectedTab, reset: true) }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterLoadedTabsForPolicyChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            refilterLoadedTabsForPolicyChange()
        }
    }

    // MARK: - Centered 720pt Profile Header (1:1 iOS ProfileHeaderCell)

    private var profileHeaderSection: some View {
        let profile = detail?.profile
        let user = detail?.user
        let bgURL = profile?.backgroundImageUrl ?? ""
        let totalWorks = (profile?.totalIllusts ?? 0) + (profile?.totalManga ?? 0)
        let hasStats = profile != nil && (totalWorks > 0 || (profile?.totalFollowUsers ?? 0) > 0 || (profile?.totalNovels ?? 0) > 0)

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                VStack(spacing: 0) {
                    ZStack {
                        if !bgURL.isEmpty {
                            MacAsyncImageView(urlString: bgURL, maxPixelSize: 1400, contentMode: .fill)
                        } else {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 172).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06), lineWidth: 0.75))

                    HStack(spacing: 8) {
                        Spacer(minLength: 96)
                        if !isMe {
                            if appState.runtime.settings.subscriptionListsEnabled {
                                addToListControlButton
                            }
                            followControlButton
                        }
                        trailingActionsMenu
                    }
                    .padding(.top, 10).padding(.trailing, 4).frame(minHeight: 44, alignment: .topTrailing)
                }

                // 78pt outer canvas-color cutout ring (`4pt` ring) enclosing 70pt circular avatar
                ZStack {
                    Circle().fill(canvasBackground)
                    Group {
                        if let avatarURL = user?.profileImageUrls.medium, !avatarURL.isEmpty {
                            MacAsyncImageView(urlString: avatarURL, maxPixelSize: 240, contentMode: .fill)
                        } else {
                            ZStack {
                                Circle().fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.primary.opacity(0.07))
                                Image(systemName: "person.crop.circle.fill").font(.system(size: 34)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .frame(width: 70, height: 70).clipShape(Circle())
                }
                .frame(width: 78, height: 78).padding(.leading, 12).padding(.bottom, 5)
            }
            .padding(.top, 12)

            Text(displayName)
                .font(.system(size: 21, weight: .bold)).foregroundStyle(.primary).lineLimit(1)
                .padding(.top, 2).padding(.horizontal, 4)

            statsRow(profile: profile, totalWorks: totalWorks, hasStats: hasStats)
                .padding(.top, 3).padding(.horizontal, 4)

            if detail != nil {
                bioPreviewRow.padding(.top, 4).padding(.horizontal, 4)
            }

            primaryTabSwitcher.padding(.top, 14)

            if selectedTab == .bookmarks && isMe {
                bookmarkVisibilityBar.padding(.top, 10)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, 20).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func statsRow(profile: PixivUserProfile?, totalWorks: Int, hasStats: Bool) -> some View {
        HStack(spacing: 6) {
            Text("ID \(userId)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if let profile, hasStats {
                Text("·").font(.caption).foregroundStyle(.tertiary)
                Button(action: openArtistFollowing) {
                    HStack(spacing: 2) {
                        Text(String(format: PixAPL10n.text("profile_stat_following_format", language: lang, fallback: "关注 %d"), profile.totalFollowUsers))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                }.buttonStyle(.plain)

                Text("·").font(.caption).foregroundStyle(.tertiary)
                let worksText = String(format: PixAPL10n.text("profile_stat_works_format", language: lang, fallback: "作品 %d"), totalWorks)
                let novelsPart = profile.totalNovels > 0
                    ? " · " + String(format: PixAPL10n.text("profile_stat_novels_format", language: lang, fallback: "小说 %d"), profile.totalNovels)
                    : ""
                Text(worksText + novelsPart).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if isLoadingDetail {
                ProgressView().controlSize(.mini).padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
    }

    private var bioPreviewRow: some View {
        let preview = collapsedBioPreview
        let detailWord = preview.isEmpty
            ? PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
            : PixAPL10n.text("profile_tab_about", language: lang, fallback: "详情")
        return Button { showDetailSheet = true } label: {
            HStack(spacing: 5) {
                if !preview.isEmpty {
                    MacTranslatedText(preview, priority: .normal, debounceMs: 30)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                HStack(spacing: 2) {
                    Text(detailWord)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                }
                .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var primaryTabSwitcher: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        return HStack {
            Spacer(minLength: 0)
            MacGlassSegmentedCapsule(
                options: MacUserProfileTab.allCases,
                selection: $selectedTab,
                spacing: 4,
                font: .system(size: 13.5),
                horizontalPadding: 16,
                verticalPadding: 6,
                animation: .spring(duration: 0.24, bounce: 0.12),
                useSolidFallback: isSnapshotRun,
                title: { $0.title(language: lang) }
            )
            Spacer(minLength: 0)
        }
    }

    private var bookmarkVisibilityBar: some View {
        HStack {
            Spacer(minLength: 0)
            MacGlassSegmentedCapsule(
                options: MacPublicPrivateScope.allCases,
                selection: $bookmarkRestrict,
                spacing: 3,
                font: .caption,
                horizontalPadding: 12,
                verticalPadding: 4.5,
                title: { $0.title(language: lang) },
                onSelect: { _ in fetchTab(.bookmarks, reset: true) }
            )
            Spacer(minLength: 0)
        }
    }

    private var addToListControlButton: some View {
        Menu {
            MacSubscriptionCreatorDirectMenuItems(
                creator: SubscriptionCreatorItem(
                    userId: userId,
                    name: displayName,
                    avatarURL: detail?.user.profileImageUrls.medium
                ),
                entrySourceMode: entrySourceMode,
                createMode: selectedTab == .novel ? .novel : (entrySourceMode ?? .illust)
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(PixAPL10n.text("subscription_add_to_list_short", language: lang, fallback: "加入清单"))
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // 用户决策（书面批准）：画师主页关注按钮支持长按/右键菜单进行悄悄关注（单点维持公开关注/取消关注）。
    private var followControlButton: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        let btn = Button { toggleFollow(privateFollow: false) } label: {
            HStack(spacing: 5) {
                if isUpdatingFollow { ProgressView().controlSize(.mini) }
                else { Image(systemName: isFollowed ? "checkmark" : "plus").font(.system(size: 11, weight: .bold)) }
                Text(isFollowed ? PixAPL10n.text("followed", language: lang, fallback: "已关注") : PixAPL10n.text("follow", language: lang, fallback: "关注"))
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(isFollowed ? Color.primary : Color.white)
            .padding(.horizontal, 16).padding(.vertical, 7)
        }
        .buttonStyle(.plain).disabled(isUpdatingFollow)

        return Group {
            if isSnapshotRun {
                btn
                    .background(isFollowed ? Color.primary.opacity(0.08) : Color.accentColor, in: Capsule())
                    .overlay(Capsule().strokeBorder(isFollowed ? Color.primary.opacity(0.12) : Color.clear, lineWidth: 0.75))
            } else {
                btn.glassEffect(isFollowed ? .regular.interactive() : .regular.tint(Color.accentColor).interactive(), in: .capsule)
            }
        }
        .contextMenu {
            Button { toggleFollow(privateFollow: true) } label: {
                Label(PixAPL10n.text("profile_private_follow", language: lang, fallback: "悄悄关注"), systemImage: "lock")
            }
            if isFollowed {
                Button(role: .destructive) { unfollowArtist() } label: {
                    Label(PixAPL10n.text("unfollow", language: lang, fallback: "取消关注"), systemImage: "person.badge.minus")
                }
            }
        }
    }

    private var trailingActionsMenu: some View {
        Menu {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("https://www.pixiv.net/users/\(userId)", forType: .string)
                appState.showToast(PixAPL10n.text("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(PixAPL10n.text("share", language: lang, fallback: "分享"), systemImage: "square.and.arrow.up")
            }
            if !isMe {
                MacSubscriptionCreatorMenuContent(
                    creator: SubscriptionCreatorItem(
                        userId: userId,
                        name: displayName,
                        avatarURL: detail?.user.profileImageUrls.medium
                    ),
                    entrySourceMode: entrySourceMode,
                    createMode: selectedTab == .novel ? .novel : (entrySourceMode ?? .illust)
                )
                Divider()
                Button(role: .destructive) { appState.muteUser(userId: userId, name: displayName) } label: {
                    Label(PixAPL10n.text("mute_artist", language: lang, fallback: "屏蔽画师"), systemImage: "hand.raised")
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).frame(width: 32, height: 32)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .glassEffect(.regular.interactive(), in: .circle)
    }

    // MARK: - Active Tab Content

    @ViewBuilder
    private var activeTabBody: some View {
        switch selectedTab {
        case .illust: artworkTabView(items: $illusts, isLoaded: illustLoaded, tab: .illust)
        case .manga: artworkTabView(items: $mangas, isLoaded: mangaLoaded, tab: .manga)
        case .bookmarks: artworkTabView(items: $bookmarks, isLoaded: bookmarkLoaded, tab: .bookmarks)
        case .novel:
            if isLoadingTab && novels.isEmpty {
                VStack(spacing: 0) { profileHeaderSection; loadingPlaceholder }
            } else if let error = tabError, novels.isEmpty {
                VStack(spacing: 0) { profileHeaderSection; errorPlaceholder(error) { fetchTab(.novel, reset: true) } }
            } else if novelLoaded && novels.isEmpty {
                VStack(spacing: 0) { profileHeaderSection; emptyPlaceholder }
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        profileHeaderSection
                        MacNovelCardGridView(
                            novels: novels, rankOffset: nil, isLoadingMore: isLoadingMoreTab,
                            enableAIFilter: true,
                            onReachEnd: { fetchTab(.novel, reset: false) },
                            onAction: { action in
                                appState.handleNovelAction(action) { id, state in
                                    if let idx = novels.firstIndex(where: { $0.id == id }) { novels[idx].isBookmarked = state }
                                }
                            }
                        )
                        .padding(.horizontal, 18).padding(.bottom, 24)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func artworkTabView(items: Binding<[PixivIllust]>, isLoaded: Bool, tab: MacUserProfileTab) -> some View {
        if isLoadingTab && items.wrappedValue.isEmpty {
            VStack(spacing: 0) { profileHeaderSection; loadingPlaceholder }
        } else if let error = tabError, items.wrappedValue.isEmpty {
            VStack(spacing: 0) { profileHeaderSection; errorPlaceholder(error) { fetchTab(tab, reset: true) } }
        } else if isLoaded && items.wrappedValue.isEmpty {
            VStack(spacing: 0) { profileHeaderSection; emptyPlaceholder }
        } else {
            MacWaterfallCollectionView(
                illusts: items.wrappedValue, rankOffset: nil, isLoadingMore: isLoadingMoreTab,
                allowAI: true, enableAIFilter: false, headerView: AnyView(profileHeaderSection),
                onReachEnd: { fetchTab(tab, reset: false) },
                onAction: { action in
                    appState.handleArtworkAction(
                        action,
                        onBookmarkChanged: { id, state in
                            if let idx = items.wrappedValue.firstIndex(where: { $0.id == id }) { items.wrappedValue[idx].isBookmarked = state }
                        },
                        onMuted: { _ in
                            refilterLoadedTabsForPolicyChange()
                        }
                    )
                }
            )
        }
    }

    private var loadingPlaceholder: some View {
        MacStatusPlaceholderView(state: .loading(), language: lang)
    }

    private var emptyPlaceholder: some View {
        MacStatusPlaceholderView(state: .empty(), language: lang)
    }

    private func errorPlaceholder(_ message: String, retry: @escaping () -> Void) -> some View {
        MacStatusPlaceholderView(state: .error(message: message, onRetry: retry), language: lang)
    }

    // MARK: - Networking & Navigation

    private func openArtistFollowing() {
        if let windowNavigator { windowNavigator(.userFollowing(userId: userId, name: displayName)) }
        else { appState.openUserFollowing(userId: userId, name: displayName) }
    }

    private func loadUserDetail() {
        isLoadingDetail = true; let rt = appState.runtime; let uid = userId
        Task {
            do {
                let fetched = try await rt.api.getUserDetail(userId: uid)
                await MainActor.run { detail = fetched; isFollowed = fetched.user.isFollowed ?? false; isLoadingDetail = false }
            } catch { await MainActor.run { isLoadingDetail = false } }
        }
    }

    private func loadTabIfNeeded(_ tab: MacUserProfileTab) {
        switch tab {
        case .illust: if !illustLoaded { fetchTab(.illust, reset: true) }
        case .manga: if !mangaLoaded { fetchTab(.manga, reset: true) }
        case .novel: if !novelLoaded { fetchTab(.novel, reset: true) }
        case .bookmarks: if !bookmarkLoaded { fetchTab(.bookmarks, reset: true) }
        }
    }

    private func fetchTab(_ tab: MacUserProfileTab, reset: Bool) {
        let currentCursor: String? = switch tab {
        case .illust: illustNextURL
        case .manga: mangaNextURL
        case .novel: novelNextURL
        case .bookmarks: bookmarkNextURL
        }
        if reset {
            tabTask?.cancel(); tabGen &+= 1; isLoadingTab = true; isLoadingMoreTab = false; tabError = nil
        } else {
            guard !isLoadingTab, !isLoadingMoreTab, let cursor = currentCursor, !cursor.isEmpty else { return }
            isLoadingMoreTab = true
        }
        let gen = tabGen; let cursor = reset ? nil : currentCursor
        let restrict = isMe ? bookmarkRestrict.rawValue : "public"
        let uid = userId; let rt = appState.runtime

        tabTask = Task {
            do {
                switch tab {
                case .illust:
                    let resp = try await rt.api.getUserIllusts(userId: uid, type: "illust", nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { applyIllustPage(filtered, nextUrl: resp.nextUrl, reset: reset, gen: gen, items: &illusts, nextURL: &illustNextURL, loaded: &illustLoaded) }
                case .manga:
                    let resp = try await rt.api.getUserIllusts(userId: uid, type: "manga", nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { applyIllustPage(filtered, nextUrl: resp.nextUrl, reset: reset, gen: gen, items: &mangas, nextURL: &mangaNextURL, loaded: &mangaLoaded) }
                case .novel:
                    let resp = try await rt.api.getUserNovels(userId: uid, nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard tabGen == gen else { return }
                        let visible = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: true, runtime: rt)
                        isLoadingTab = false; isLoadingMoreTab = false; novelLoaded = true
                        novelNextURL = (!resp.novels.isEmpty && resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                        if reset { novels = visible }
                        else { let s = Set(novels.map(\.id)); novels.append(contentsOf: visible.filter { !s.contains($0.id) }) }
                    }
                case .bookmarks:
                    let resp = try await rt.api.getUserBookmarks(userId: uid, restrict: restrict, nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { applyIllustPage(filtered, nextUrl: resp.nextUrl, reset: reset, gen: gen, items: &bookmarks, nextURL: &bookmarkNextURL, loaded: &bookmarkLoaded) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard tabGen == gen else { return }
                    isLoadingTab = false; isLoadingMoreTab = false; tabError = error.localizedDescription
                    switch tab {
                    case .illust: illustLoaded = true
                    case .manga: mangaLoaded = true
                    case .novel: novelLoaded = true
                    case .bookmarks: bookmarkLoaded = true
                    }
                }
            }
        }
    }

    private func applyIllustPage(
        _ filteredIllusts: [PixivIllust], nextUrl: String?, reset: Bool, gen: UInt64,
        items: inout [PixivIllust], nextURL: inout String?, loaded: inout Bool
    ) {
        guard tabGen == gen else { return }
        isLoadingTab = false; isLoadingMoreTab = false; loaded = true
        nextURL = (nextUrl?.isEmpty == false) ? nextUrl : nil
        if reset { items = filteredIllusts }
        else { let s = Set(items.map(\.id)); items.append(contentsOf: filteredIllusts.filter { !s.contains($0.id) }) }
    }

    private func refilterLoadedTabsForPolicyChange() {
        let rt = appState.runtime
        if !novels.isEmpty {
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: true, runtime: rt)
        }
        let curIllusts = illusts
        let curMangas = mangas
        let curBookmarks = bookmarks
        guard !curIllusts.isEmpty || !curMangas.isEmpty || !curBookmarks.isEmpty else { return }
        Task {
            async let fIllusts = curIllusts.isEmpty ? [] : rt.filterMuted(curIllusts, allowAI: true)
            async let fMangas = curMangas.isEmpty ? [] : rt.filterMuted(curMangas, allowAI: true)
            async let fBookmarks = curBookmarks.isEmpty ? [] : rt.filterMuted(curBookmarks, allowAI: true)
            let (nextIllusts, nextMangas, nextBookmarks) = await (fIllusts, fMangas, fBookmarks)
            await MainActor.run {
                if !curIllusts.isEmpty { illusts = nextIllusts }
                if !curMangas.isEmpty { mangas = nextMangas }
                if !curBookmarks.isEmpty { bookmarks = nextBookmarks }
            }
        }
    }

    private func updateFollow(follow: Bool, restrict: String) {
        guard !isUpdatingFollow else { return }
        isUpdatingFollow = true
        let uid = userId
        Task { @MainActor in
            defer { isUpdatingFollow = false }
            if await appState.setUserFollow(
                userId: uid,
                followed: follow,
                restrict: restrict,
                clearFeedCacheOnUnfollow: true
            ) {
                isFollowed = follow
                detail?.user.isFollowed = follow
            }
        }
    }

    private func toggleFollow(privateFollow: Bool) {
        if privateFollow { updateFollow(follow: true, restrict: "private") }
        else { updateFollow(follow: !isFollowed, restrict: "public") }
    }

    private func unfollowArtist() { updateFollow(follow: false, restrict: "public") }
}

// MARK: - Artist Detail Modal Sheet

private struct MacArtistDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let detail: PixivUserDetailResponse; let language: AppLanguage; let onToast: (String) -> Void

    @State private var translatedBio: String?; @State private var showTranslatedBio = false
    @State private var isTranslatingBio = false; @State private var bioHandle: TranslationHandle?

    private var rawBio: String { detail.user.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private func t(_ key: String, _ fallback: String) -> String { PixAPL10n.text(key, language: language, fallback: fallback) }

    var body: some View {
        let p = detail.profile
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                MacAsyncImageView(urlString: detail.user.profileImageUrls.medium, maxPixelSize: 200, contentMode: .fill)
                    .frame(width: 54, height: 54).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.user.name).font(.title3.weight(.bold))
                    Text("ID: \(detail.user.id)" + (detail.user.account.isEmpty ? "" : " · @\(detail.user.account)")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("copy_id", "复制 ID")) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(String(detail.user.id), forType: .string)
                    onToast(t("copied", "已复制 ID") + " · \(detail.user.id)")
                }.buttonStyle(.bordered).controlSize(.small)
            }

            HStack(spacing: 0) {
                statBadge(p.totalFollowUsers, t("quick_view_following", "关注"))
                statBadge(p.totalIllusts, t("home_tab_illust", "插画"))
                statBadge(p.totalManga, t("home_tab_manga", "漫画"))
                statBadge(p.totalNovels, t("home_tab_novel", "小说"))
                statBadge(p.totalIllustBookmarksPublic, t("bookmark", "收藏"))
            }.padding(.vertical, 8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !rawBio.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(t("bio", "个人简介")).font(.caption.weight(.semibold)).foregroundStyle(.secondary); Spacer()
                                if TranslationService.shared.canTranslate {
                                    Button(action: toggleBioTranslation) {
                                        HStack(spacing: 4) {
                                            if isTranslatingBio { ProgressView().controlSize(.mini) } else { Image(systemName: "translate").font(.caption) }
                                            Text(showTranslatedBio ? t("show_original", "查看原文") : t("translate", "翻译")).font(.caption.weight(.medium))
                                        }.foregroundStyle(showTranslatedBio ? Color.accentColor : .secondary)
                                    }.buttonStyle(.plain).disabled(isTranslatingBio)
                                }
                            }
                            Text((showTranslatedBio ? translatedBio : nil) ?? rawBio).font(.body).textSelection(.enabled)
                        }
                    }
                    if let region = p.region, !region.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t("region", "地区")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(region).font(.subheadline).textSelection(.enabled)
                        }
                    }
                    if let webpage = p.webpage, !webpage.isEmpty, let url = URL(string: webpage) {
                        detailLinkRow(icon: "globe", title: t("webpage", "主页"), subtitle: webpage, url: url)
                    }
                    if let twitter = p.twitterAccount, !twitter.isEmpty, let url = URL(string: p.twitterUrl ?? "https://x.com/\(twitter)") {
                        detailLinkRow(icon: "at", title: "Twitter / X", subtitle: "@\(twitter)", url: url)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack { Spacer(); Button(t("close", "关闭")) { dismiss() }.buttonStyle(.borderedProminent) }
        }
        .padding(22).frame(width: 500, height: 460)
        .onAppear {
            if TranslationService.shared.canTranslate && !rawBio.isEmpty && translatedBio == nil && !isTranslatingBio {
                toggleBioTranslation()
            }
        }
        .onDisappear { bioHandle?.cancel(); bioHandle = nil }
    }

    private func statBadge(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.subheadline.weight(.bold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private func toggleBioTranslation() {
        if showTranslatedBio { showTranslatedBio = false; return }
        if translatedBio != nil { showTranslatedBio = true; return }
        guard TranslationService.shared.canTranslate, !rawBio.isEmpty else { return }
        isTranslatingBio = true; bioHandle?.cancel()
        bioHandle = TranslationService.shared.translate(text: rawBio, priority: .high, debounceMs: 20) { result in
            isTranslatingBio = false
            if case let .translated(text, _) = result {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { translatedBio = cleaned; showTranslatedBio = true }
            }
        }
    }

    private func detailLinkRow(icon: String, title: String, subtitle: String, url: URL) -> some View {
        Button { openURL(url) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(.plain)
    }
}
