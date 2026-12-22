import PixAPCore
import UIKit

/// Captures originating runtime, account scope, clear epoch, and per-work deletion version
/// when an artwork detail opens so delayed async writes never leak across accounts/DemoMode
/// or resurrect cleared history.
struct MangaProgressOriginContext {
    weak var runtime: PixAPRuntime?
    let scope: AuthSessionManager.ActiveAccountScopeSnapshot
    let clearEpoch: UInt64
    let deletionVersion: UInt64

    @MainActor
    static func capture(illustId: Int) -> MangaProgressOriginContext {
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        return MangaProgressOriginContext(
            runtime: rt,
            scope: scope,
            clearEpoch: rt.mangaContinueReadingStore.currentClearEpoch(for: scope),
            deletionVersion: rt.mangaContinueReadingStore.currentDeletionVersion(illustId: illustId, for: scope)
        )
    }
}

// MARK: - 3.0 Manga Continue Reading Progress & Resume Handoff

extension ArtworkDetailViewController {
    /// Jumps straight to the saved continue-reading page once full manga pages have finished laying out.
    func applyPendingMangaResumePageIfNeeded() {
        guard initialMangaPageIndex > 0,
              !didApplyInitialMangaPageJump,
              didCompleteDetailFetch,
              renderedPages.indices.contains(initialMangaPageIndex) else {
            return
        }
        didApplyInitialMangaPageJump = true
        let targetPage = initialMangaPageIndex
        DispatchQueue.main.async { [weak self] in
            guard let self, self.renderedPages.indices.contains(targetPage) else { return }
            self.scrollToMediaPage(at: targetPage, animated: false)
            self.recordMangaContinueReadingIfEligible(pageIndex: targetPage)
        }
    }

    /// Records real manga reading progress (including series info and full content-filter metadata)
    /// into `MangaContinueReadingStore` across every entry point (Home, Ranking, Feed, Search, Bookmarks).
    func recordMangaContinueReadingIfEligible(pageIndex explicitPage: Int? = nil) {
        let rt = PixAPRuntime.shared
        guard mangaProgressOrigin.runtime === rt else { return }
        let liveScope = rt.auth.activeScopeSnapshot
        guard liveScope.matchesActiveSession(mangaProgressOrigin.scope),
              rt.isDemoMode == mangaProgressOrigin.scope.isDemoMode else {
            return
        }

        let seriesId = (detail.seriesId ?? 0) > 0 ? detail.seriesId : nil
        let isEligibleMedia = isMangaArtwork || seriesId != nil
        guard isEligibleMedia else { return }

        let totalPages = max(
            renderedPages.count,
            detail.expectedPageCount ?? initialCard.pageCount,
            1
        )
        guard seriesId != nil || totalPages >= MangaContinueReadingStore.minimumStandalonePageCount else {
            return
        }
        // Wait for authoritative detail fetch before persisting progress so seriesId/tags/xRestrict
        // are complete and we don't prematurely mark a 1-page placeholder as finished.
        guard didCompleteDetailFetch else { return }

        let rawPage = explicitPage ?? currentVisibleMediaPageIndex()
        let clampedPage = min(max(0, rawPage), totalPages - 1)
        let coverCandidates: [String?] = [
            detail.pages.first?.canonicalPreviewUrl,
            detail.pages.first?.previewUrl,
            detail.pages.first?.lowPreviewUrl,
            detail.pages.first?.originalUrl,
            initialCard.imageUrl,
            initialCard.imagePath,
            detail.pages.first?.previewPath,
        ]
        let canonicalCoverURL = coverCandidates.compactMap { $0 }.first { ref in
            !ref.isEmpty && !ref.hasPrefix("/")
        }
        if lastRecordedMangaProgressPage == clampedPage {
            if let canonicalCoverURL {
                rt.mangaContinueReadingStore.updateCoverURL(canonicalCoverURL, forIllustId: artworkID, liveScope: liveScope)
            }
            return
        }
        lastRecordedMangaProgressPage = clampedPage

        let tagNames = detail.tags.isEmpty ? initialCard.tags : detail.tags.map(\.name)
        let isR18G = initialCard.effectiveIsR18G || ArtworkCardItem.inferIsR18G(isR18G: false, tags: tagNames)
        let isNsfw = detail.isNsfw || initialCard.effectiveIsR18 || isR18G
        let isSpoiler = initialCard.effectiveIsSpoiler || ArtworkCardItem.inferIsSpoiler(isSpoiler: false, tags: tagNames)
        let isAI = detail.isAI || initialCard.isAI
        let coverURL = canonicalCoverURL ?? coverCandidates.compactMap { $0 }.first(where: { !$0.isEmpty })

        let entry = MangaContinueReadingStore.Entry(
            illustId: artworkID,
            seriesId: seriesId,
            seriesTitle: detail.seriesTitle,
            title: detail.title.isEmpty ? initialCard.title : detail.title,
            authorId: detail.authorId > 0 ? detail.authorId : initialCard.authorId,
            authorName: detail.authorName.isEmpty ? initialCard.authorName : detail.authorName,
            coverURL: coverURL,
            pageIndex: clampedPage,
            pageCount: totalPages,
            isNsfw: isNsfw,
            isR18G: isR18G,
            isSpoiler: isSpoiler,
            isAI: isAI,
            tags: tagNames,
            hasContentMetadata: true
        )
        rt.mangaContinueReadingStore.record(
            entry,
            liveScope: liveScope,
            expectedScope: mangaProgressOrigin.scope,
            expectedClearEpoch: mangaProgressOrigin.clearEpoch,
            expectedDeletionVersion: mangaProgressOrigin.deletionVersion
        )
    }
}
