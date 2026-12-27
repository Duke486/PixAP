import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Home → Manga (`漫画`) tab featuring an optional Infuse-style
/// Continue Reading shelf (with canonical remote cover self-healing and `0.38s` delayed
/// animated reorder on return), Recommended / Latest toggle, and `MacWaterfallCollectionView`.
// 用户决策：漫画继续阅读仅存规范远端封面（旧损坏路径自动自愈），返回先保持原位，约 0.38s 后再以流畅动画更新顺序。
struct MacHomeMangaTabView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var continueEntries: [MangaContinueReadingStore.Entry] = []
    @State private var hasLoadedContinue = false
    @State private var hasPendingContinueReorder = false
    @State private var reorderTask: Task<Void, Never>?
    @State private var coverRepairTask: Task<Void, Never>?
    @State private var repairedIds: Set<Int> = []
    @State private var hoveredContinueId: Int?
    @State private var needsRefreshOnBecomeActive = false

    private var isVisiblyActive: Bool {
        appState.isSectionVisiblyActive(.home) && appState.homeTab == .manga
    }

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        MacHomeArtworkFeedTabView(
            homeTab: .manga,
            newestTitleKey: "manga_tab_newest",
            fetchPage: { runtime, mode, cursor in
                mode == .recommended
                    ? try await runtime.api.getMangaRecommend(nextURL: cursor)
                    : try await runtime.api.getNewIllusts(contentType: "manga", nextURL: cursor)
            }
        ) {
            if appState.runtime.settings.mangaContinueReadingEnabled && !continueEntries.isEmpty {
                continueReadingShelf
            }
        }
        .onAppear {
            if !hasLoadedContinue {
                reloadContinueReading(preserveOrder: false, animated: false)
            } else if hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
        }
        .onDisappear {
            reorderTask?.cancel()
            coverRepairTask?.cancel()
        }
        .onChange(of: appState.navigationPath.count) { oldCount, newCount in
            if oldCount > 0 && newCount == 0 && hasPendingContinueReorder {
                scheduleDelayedContinueReorder()
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if isVisiblyActive {
                needsRefreshOnBecomeActive = false
                reloadContinueReading(preserveOrder: false, animated: false)
            } else {
                needsRefreshOnBecomeActive = true
            }
        }
        .onChange(of: appState.selectedSection) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                reloadContinueReading(preserveOrder: false, animated: false)
            }
        }
        .onChange(of: appState.homeTab) { _, _ in
            if needsRefreshOnBecomeActive && isVisiblyActive {
                needsRefreshOnBecomeActive = false
                reloadContinueReading(preserveOrder: false, animated: false)
            }
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            reloadContinueReading(preserveOrder: true, animated: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            hasLoadedContinue = false
            repairedIds.removeAll()
            reloadContinueReading(preserveOrder: false, animated: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            reloadContinueReading(preserveOrder: true, animated: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapHistoryDidClear)) { _ in
            hasLoadedContinue = false
            hasPendingContinueReorder = false
            reloadContinueReading(preserveOrder: false, animated: false)
        }
    }

    private var continueReadingShelf: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(macL10n("continue_reading", language: lang, fallback: "继续阅读"))
                .font(.headline)
                .padding(.horizontal, 16)

            MacHorizontalScrollView(stepWidth: 360, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(continueEntries) { entry in
                        continueMangaCard(entry)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func continueMangaCard(_ entry: MangaContinueReadingStore.Entry) -> some View {
        let decision = appState.runtime.settings.evaluateContentFilter(
            isR18: entry.isNsfw,
            isR18G: entry.isR18G,
            isSpoiler: entry.isSpoiler,
            isAI: entry.isAI,
            allowAI: false
        )
        let coverDecision: ContentFilterDecision = decision == .hide ? .replace : decision
        let isHovered = hoveredContinueId == entry.illustId

        return Button {
            hasPendingContinueReorder = true
            appState.openIllust(
                id: entry.illustId,
                title: entry.title,
                initialPageIndex: entry.pageIndex,
                forceNewWindow: NSEvent.modifierFlags.contains(.command)
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if coverDecision == .replace {
                            Color.clear
                        } else {
                            MacAsyncImageView(urlString: entry.coverURL ?? "", maxPixelSize: 480, contentMode: .fill)
                        }
                    }
                    .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 196)
                    .clipped()
                    .macContentFilterOverlay(decision: coverDecision, seed: entry.illustId)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.68)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("P\(entry.pageIndex + 1) / \(entry.pageCount)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())

                        ProgressView(value: entry.progress)
                            .tint(Color.accentColor)
                    }
                    .padding(8)
                }
                .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 196)
                .clipShape(RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous)
                        .strokeBorder(
                            isHovered ? Color.accentColor.opacity(0.65) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                            lineWidth: isHovered ? 1.2 : 0.75
                        )
                )
                .shadow(color: .black.opacity(isHovered ? (colorScheme == .dark ? 0.38 : 0.14) : 0.0), radius: isHovered ? 9 : 0, y: isHovered ? 3 : 0)

                MacTranslatedText(entry.seriesTitle ?? entry.title, priority: .normal, debounceMs: 30)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: MacLayoutTokens.continueReadingMangaCardWidth, height: 16, alignment: .leading)
            }
            .offset(y: isHovered ? -2 : 0)
            .animation(.easeOut(duration: 0.16), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredContinueId = entry.illustId }
            else if hoveredContinueId == entry.illustId { hoveredContinueId = nil }
        }
        .contextMenu {
            Button {
                hasPendingContinueReorder = true
                appState.openIllust(id: entry.illustId, title: entry.title, initialPageIndex: entry.pageIndex, forceNewWindow: false)
            } label: {
                Label(macL10n("continue_reading", language: lang, fallback: "继续阅读"), systemImage: "book.pages")
            }
            Button {
                hasPendingContinueReorder = true
                appState.openIllust(id: entry.illustId, title: entry.title, initialPageIndex: entry.pageIndex, forceNewWindow: true)
            } label: {
                Label(macL10n("mac_open_in_new_window", language: lang, fallback: "在新窗口中打开"), systemImage: "macwindow.badge.plus")
            }
            if entry.authorId > 0 {
                Button {
                    appState.openArtist(userId: entry.authorId, name: entry.authorName, sourceMode: .illust)
                } label: {
                    Label(macL10n("view_artist", language: lang, fallback: "查看画师主页"), systemImage: "person.crop.circle")
                }
            }
            Button {
                let link = "https://www.pixiv.net/artworks/\(entry.illustId)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                appState.showToast(macL10n("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(macL10n("copy_link", language: lang, fallback: "复制作品链接"), systemImage: "link")
            }
            Divider()
            Button(role: .destructive) {
                let scope = appState.runtime.auth.activeScopeSnapshot
                appState.runtime.mangaContinueReadingStore.remove(illustId: entry.illustId, for: scope)
                withAnimation(.easeInOut(duration: 0.22)) {
                    continueEntries.removeAll { $0.illustId == entry.illustId }
                }
            } label: {
                Label(macL10n("remove_from_continue_reading", language: lang, fallback: "移出继续阅读"), systemImage: "trash")
            }
        }
    }

    private func scheduleDelayedContinueReorder() {
        reorderTask?.cancel()
        reorderTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            hasPendingContinueReorder = false
            reloadContinueReading(preserveOrder: false, animated: true)
        }
    }

    private func reloadContinueReading(preserveOrder: Bool, animated: Bool) {
        let rt = appState.runtime
        let scope = rt.auth.activeScopeSnapshot
        let mute = rt.muteStore.snapshot()
        let raw = rt.mangaContinueReadingStore.recentEntries(for: scope, limit: 12)
            .filter(\.hasContentMetadata)

        let brokenIds = raw.compactMap { entry -> Int? in
            guard let url = entry.coverURL, !url.isEmpty, !url.hasPrefix("/") else { return entry.illustId }
            return nil
        }
        var repairedMap: [Int: String] = [:]
        if !brokenIds.isEmpty {
            let brokenSet = Set(brokenIds)
            if let rows = try? rt.historyStore.all() {
                for row in rows where brokenSet.contains(row.illustId) {
                    let pic = row.pictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pic.isEmpty && !pic.hasPrefix("/") {
                        repairedMap[row.illustId] = pic
                        rt.mangaContinueReadingStore.updateCoverURL(pic, forIllustId: row.illustId, liveScope: scope)
                    }
                }
            }
            let stillMissing = brokenIds.filter { repairedMap[$0] == nil && !repairedIds.contains($0) }
            if !stillMissing.isEmpty {
                repairMissingCovers(stillMissing, scope: scope)
            }
        }

        let filtered: [MangaContinueReadingStore.Entry] = raw.compactMap { entry in
            let decision = rt.settings.evaluateContentFilter(
                isR18: entry.isNsfw,
                isR18G: entry.isR18G,
                isSpoiler: entry.isSpoiler,
                isAI: entry.isAI,
                allowAI: false
            )
            guard decision != .hide else { return nil }
            let muted = mute.isMuted(
                illustId: entry.illustId,
                userId: entry.authorId,
                tags: entry.tags.map { ($0, nil) },
                isAI: entry.isAI,
                banAIEnabled: rt.settings.banAIIllust
            )
            guard !muted else { return nil }
            guard let fixedURL = repairedMap[entry.illustId] else { return entry }
            return MangaContinueReadingStore.Entry(
                illustId: entry.illustId, seriesId: entry.seriesId, seriesTitle: entry.seriesTitle,
                title: entry.title, authorId: entry.authorId, authorName: entry.authorName,
                coverURL: fixedURL, pageIndex: entry.pageIndex, pageCount: entry.pageCount,
                isNsfw: entry.isNsfw, isR18G: entry.isR18G, isSpoiler: entry.isSpoiler,
                isAI: entry.isAI, tags: entry.tags, hasContentMetadata: entry.hasContentMetadata,
                updatedAtMs: entry.updatedAtMs
            )
        }

        let resolved: [MangaContinueReadingStore.Entry]
        if preserveOrder && hasLoadedContinue {
            let byId = Dictionary(uniqueKeysWithValues: filtered.map { ($0.illustId, $0) })
            resolved = continueEntries.compactMap { byId[$0.illustId] }
        } else {
            hasLoadedContinue = true
            resolved = filtered
        }

        if resolved != continueEntries {
            if animated {
                withAnimation(.spring(duration: 0.44, bounce: 0.14)) { continueEntries = resolved }
            } else {
                continueEntries = resolved
            }
        }
    }

    private func repairMissingCovers(_ ids: [Int], scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        for id in ids { repairedIds.insert(id) }
        coverRepairTask?.cancel()
        let rt = appState.runtime
        coverRepairTask = Task { @MainActor in
            var anyRepaired = false
            for id in ids.prefix(8) {
                guard !Task.isCancelled else { return }
                if let ill = try? await rt.api.getIllustDetail(id: id, preferCache: true, expectedScope: scope) {
                    let remote = ill.cardPreviewURL(feedPreviewQuality: rt.settings.feedPreviewQuality)
                    if !remote.isEmpty && !remote.hasPrefix("/") {
                        rt.mangaContinueReadingStore.updateCoverURL(remote, forIllustId: id, liveScope: scope)
                        anyRepaired = true
                    }
                }
            }
            if anyRepaired, !Task.isCancelled, rt.auth.activeScopeSnapshot.matchesActiveSession(scope) {
                reloadContinueReading(preserveOrder: true, animated: false)
            }
        }
    }
}
