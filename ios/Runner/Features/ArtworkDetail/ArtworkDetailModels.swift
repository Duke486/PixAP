import Foundation
import UIKit

/// Full detail payload sent from Flutter (`pixez/artworkDetail`) for a single artwork.
struct ArtworkDetailPayload: Codable, Hashable {
    struct PageImage: Codable, Hashable {
        let previewPath: String?
        let previewUrl: String?
        let originalPath: String?
        let originalUrl: String?
        let width: Int
        let height: Int
    }

    struct TagItem: Codable, Hashable {
        let name: String
        let translatedName: String?
    }

    struct UgoiraFrame: Codable, Hashable {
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
    let createDate: String
    let width: Int
    let height: Int
    let isAI: Bool
    let isUgoira: Bool
    let isNsfw: Bool
    let nsfwMode: String
    let pages: [PageImage]
    let tags: [TagItem]
    let ugoiraFrames: [UgoiraFrame]?
    let related: [ArtworkCardItem]?

    /// Lightweight initial placeholder constructed directly from a feed card so
    /// the detail screen can render frame 0 immediately without waiting on Dart.
    static func fromCard(_ card: ArtworkCardItem, nsfwMode: String) -> ArtworkDetailPayload {
        ArtworkDetailPayload(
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
            createDate: "",
            width: card.width,
            height: card.height,
            isAI: card.isAI,
            isUgoira: card.isUgoira,
            isNsfw: card.nsfw,
            nsfwMode: nsfwMode,
            pages: [
                PageImage(
                    previewPath: card.imagePath,
                    previewUrl: card.imageUrl,
                    originalPath: card.imagePath,
                    originalUrl: card.imageUrl,
                    width: card.width,
                    height: card.height
                )
            ],
            tags: card.tags.map { TagItem(name: $0, translatedName: nil) },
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
