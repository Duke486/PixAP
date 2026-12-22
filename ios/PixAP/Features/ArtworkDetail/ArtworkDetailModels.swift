import Foundation
import UIKit

/// Full detail payload produced by `NativeCoreService.fetchArtworkDetail(id:)` for a single artwork.
struct ArtworkDetailPayload: Codable, Hashable, Sendable {
    struct PageImage: Codable, Hashable, Sendable {
        let lowPreviewPath: String?
        let lowPreviewUrl: String?
        let previewPath: String?
        let previewUrl: String?
        let originalPath: String?
        let originalUrl: String?
        let width: Int
        let height: Int

        init(
            lowPreviewPath: String? = nil,
            lowPreviewUrl: String? = nil,
            previewPath: String?,
            previewUrl: String?,
            originalPath: String?,
            originalUrl: String?,
            width: Int,
            height: Int
        ) {
            self.lowPreviewPath = lowPreviewPath
            self.lowPreviewUrl = lowPreviewUrl
            self.previewPath = previewPath
            self.previewUrl = previewUrl
            self.originalPath = originalPath
            self.originalUrl = originalUrl
            self.width = width
            self.height = height
        }
    }

    struct TagItem: Codable, Hashable, Sendable {
        let name: String
        let translatedName: String?
    }

    struct UgoiraFrame: Codable, Hashable, Sendable {
        let path: String?
        let url: String?
        let delayMs: Int
    }

    let id: Int
    let title: String
    let caption: String
    let authorId: Int
    let authorName: String
    let authorAvatarPath: String?
    let authorAvatarUrl: String?
    var isFollowed: Bool
    var isBookmarked: Bool
    var totalBookmarks: Int
    let totalView: Int
    var totalComments: Int?
    let createDate: String
    let width: Int
    let height: Int
    let expectedPageCount: Int?
    let isAI: Bool
    let isUgoira: Bool
    let isNsfw: Bool
    let nsfwMode: String
    let zoomIsOriginal: Bool?
    let pages: [PageImage]
    let tags: [TagItem]
    let tools: [String]?
    let seriesId: Int?
    let seriesTitle: String?
    let ugoiraFrames: [UgoiraFrame]?
    var related: [ArtworkCardItem]?

    /// Lightweight initial placeholder constructed directly from a feed card so
    /// the detail screen can render frame 0 immediately before full detail finishes loading.
    static func fromCard(_ card: ArtworkCardItem, nsfwMode: String) -> ArtworkDetailPayload {
        // Resolve real aspect ratio from RAM-cached card image if the card only carried
        // generic placeholder dimensions (e.g., History or Spotlight entries).
        var resolvedW = max(card.width, 1)
        var resolvedH = max(card.height, 1)
        let looksLikePlaceholder = (resolvedW == 1000 && (resolvedH == 1000 || resolvedH == 1080))
        if looksLikePlaceholder,
           !Self.isCroppedSquareThumbnail(path: card.imagePath, url: card.imageUrl),
           let cached = NativeArtworkImageLoader.shared.cachedImage(
               path: card.imagePath,
               url: card.imageUrl,
               blurred: false
           ),
           cached.size.width > 1, cached.size.height > 1 {
            resolvedW = max(1, Int(round(cached.size.width * cached.scale)))
            resolvedH = max(1, Int(round(cached.size.height * cached.scale)))
        }
        return ArtworkDetailPayload(
            id: card.id,
            title: card.title,
            caption: "",
            authorId: card.authorId,
            authorName: card.authorName,
            authorAvatarPath: nil,
            authorAvatarUrl: nil,
            isFollowed: false,
            isBookmarked: card.isBookmarked,
            totalBookmarks: 0,
            totalView: 0,
            totalComments: nil,
            createDate: "",
            width: resolvedW,
            height: resolvedH,
            expectedPageCount: max(1, card.pageCount),
            isAI: card.isAI,
            isUgoira: card.isUgoira,
            isNsfw: card.nsfw,
            nsfwMode: nsfwMode,
            zoomIsOriginal: nil,
            pages: [
                PageImage(
                    lowPreviewPath: nil,
                    lowPreviewUrl: nil,
                    previewPath: card.imagePath,
                    previewUrl: card.imageUrl,
                    originalPath: card.imagePath,
                    originalUrl: card.imageUrl,
                    width: resolvedW,
                    height: resolvedH
                )
            ],
            tags: card.tags.map { TagItem(name: $0, translatedName: nil) },
            tools: nil,
            seriesId: nil,
            seriesTitle: nil,
            ugoiraFrames: nil,
            related: nil
        )
    }
    /// Returns `true` when the thumbnail URL/path appears to be a center-cropped Pixiv square
    /// preview (`_square1200`, `c/360x360`, `c/240x240`, etc.) whose aspect ratio is 1:1
    /// regardless of the artwork's true dimensions.
    static func isCroppedSquareThumbnail(path: String?, url: String?) -> Bool {
        let candidate = (url ?? path ?? "").lowercased()
        guard !candidate.isEmpty else { return false }
        return candidate.contains("_square")
            || candidate.contains("/c/360x360")
            || candidate.contains("/c/240x240")
            || candidate.contains("/c/128x128")
    }
}

/// Pure scroll-anchor helper used when an artwork detail page adjusts its aspect ratio
/// after loading its real bitmap.
enum ArtworkDetailScrollAnchor {
    /// Compensates `scrollView.contentOffset.y` ONLY when the user has already scrolled
    /// away from the top AND the resized page begins strictly above the current viewport top.
    /// Returns the newly applied `contentOffset.y` if an adjustment was made, or `nil` otherwise.
    @MainActor
    @discardableResult
    static func applyPageResizeCompensation(
        in scrollView: UIScrollView,
        pageMinYInScroll: CGFloat,
        oldHeight: CGFloat,
        newHeight: CGFloat
    ) -> CGFloat? {
        guard oldHeight > 1 else { return nil }
        let delta = newHeight - oldHeight
        guard abs(delta) > 0.5 else { return nil }

        let minOffsetY = -scrollView.contentInset.top
        let currentY = scrollView.contentOffset.y
        // Never push the viewport away from the top while resting at the top
        // (e.g., page 0 resolving from a placeholder/square thumbnail to its real portrait ratio).
        guard currentY > minOffsetY + 4 else { return nil }
        // Only compensate pages whose top edge sits strictly above the current viewport top.
        guard pageMinYInScroll < currentY - 1 else { return nil }

        scrollView.layoutIfNeeded()
        let maxOffsetY = max(
            minOffsetY,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom
        )
        let targetY = min(max(minOffsetY, currentY + delta), maxOffsetY)
        guard abs(targetY - currentY) > 0.5 else { return nil }
        scrollView.contentOffset.y = targetY
        return targetY
    }
}

/// Protocol implemented by feed view controllers (`HomeFeedViewController`,
/// `RankingViewController`, etc.) that can present `ArtworkPagerViewController`
/// with a live, dynamic zoom transition source view.
protocol ArtworkZoomSourceProviding: AnyObject {
    func sourceImageView(forArtworkID id: Int) -> UIView?
    func requestMoreArtworksForPager()
}

/// Validates a candidate `.zoom` transition source view before handing it to UIKit.
/// Returning a detached, hidden, zero-sized, or cross-window view causes UIKit's
/// `-[UIView(UIMorphableInternal) _morphPreviewFromCurrentState:]` assertion crash on iOS 26+.
@MainActor
enum PixAPZoomTransitionValidator {
    static func validSourceView(_ candidate: UIView?, in expectedWindow: UIWindow? = nil) -> UIView? {
        guard let view = candidate,
              let win = view.window,
              !win.isHidden else {
            return nil
        }
        if let expectedWindow, win !== expectedWindow {
            return nil
        }
        guard view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        var cursor: UIView? = view
        while let current = cursor {
            if current.isHidden || current.alpha <= 0.01 || current.bounds.width < 1 || current.bounds.height < 1 {
                return nil
            }
            cursor = current.superview
        }
        let rectInWindow = view.convert(view.bounds, to: win)
        guard !rectInWindow.isNull,
              !rectInWindow.isInfinite,
              rectInWindow.width >= 1,
              rectInWindow.height >= 1,
              rectInWindow.origin.x.isFinite,
              rectInWindow.origin.y.isFinite else {
            return nil
        }
        return view
    }
}
