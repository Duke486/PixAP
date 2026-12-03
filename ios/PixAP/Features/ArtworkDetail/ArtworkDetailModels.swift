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
}

/// Protocol implemented by feed view controllers (`HomeFeedViewController`,
/// `RankingViewController`, etc.) that can present `ArtworkPagerViewController`
/// with a live, dynamic zoom transition source view.
protocol ArtworkZoomSourceProviding: AnyObject {
    func sourceImageView(forArtworkID id: Int) -> UIView?
    func requestMoreArtworksForPager()
}
