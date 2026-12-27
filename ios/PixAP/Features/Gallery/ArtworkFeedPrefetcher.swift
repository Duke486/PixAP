import Foundation
import PixAPCore
import UIKit

/// Shared, low-priority `UICollectionViewDataSourcePrefetching` adapter that pre-warms
/// `NativeArtworkImageLoader`'s RAM cache using the exact same `ArtworkGridCell` pixel
/// downsample buckets while strictly yielding priority to visible cells.
@MainActor
final class ArtworkFeedPrefetcher: NSObject, UICollectionViewDataSourcePrefetching {
    private var tokensByIndexPath: [IndexPath: UUID] = [:]
    private let maxActivePrefetches = 8
    private let itemProvider: (IndexPath) -> ArtworkCardItem?
    private let nsfwModeProvider: () -> String
    private let columnsProvider: () -> Int

    init(
        itemProvider: @escaping (IndexPath) -> ArtworkCardItem?,
        nsfwModeProvider: @escaping () -> String,
        columnsProvider: @escaping () -> Int
    ) {
        self.itemProvider = itemProvider
        self.nsfwModeProvider = nsfwModeProvider
        self.columnsProvider = columnsProvider
        super.init()
    }

    deinit {
        for token in tokensByIndexPath.values {
            NativeArtworkImageLoader.shared.cancel(token)
        }
    }

    func cancelAll() {
        for token in tokensByIndexPath.values {
            NativeArtworkImageLoader.shared.cancel(token)
        }
        tokensByIndexPath.removeAll(keepingCapacity: true)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard !indexPaths.isEmpty else { return }
        let nsfwMode = nsfwModeProvider()
        let cols = max(1, columnsProvider())
        let horizontalInsets: CGFloat
        let columnSpacing: CGFloat
        if let waterfall = collectionView.collectionViewLayout as? WaterfallLayout {
            horizontalInsets = waterfall.sectionInsets.left + waterfall.sectionInsets.right
            columnSpacing = waterfall.columnSpacing
        } else {
            horizontalInsets = 24
            columnSpacing = 10
        }
        let availW = max(120, collectionView.bounds.width - horizontalInsets - CGFloat(cols - 1) * columnSpacing)
        let cardWidth = availW / CGFloat(cols)
        let scale = max(collectionView.traitCollection.displayScale, 2.0)

        for indexPath in indexPaths {
            guard tokensByIndexPath.count < maxActivePrefetches else { break }
            guard tokensByIndexPath[indexPath] == nil,
                  let item = itemProvider(indexPath) else { continue }
            let effectiveMode = item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
            guard effectiveMode != "replace" else { continue }
            let blurred = (effectiveMode == "mask")
            let maxPx = ArtworkGridCell.targetMaxPixelDimension(
                for: item,
                cardWidth: cardWidth,
                displayScale: scale
            )
            if NativeArtworkImageLoader.shared.cachedImage(
                path: item.imagePath,
                url: item.imageUrl,
                blurred: blurred,
                maxPixelDimension: maxPx
            ) != nil {
                continue
            }
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: item.imagePath,
                url: item.imageUrl,
                blurred: blurred,
                priority: false,
                maxPixelDimension: maxPx,
                completion: { [weak self] _ in
                    self?.tokensByIndexPath.removeValue(forKey: indexPath)
                }
            ) {
                tokensByIndexPath[indexPath] = token
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            if let token = tokensByIndexPath.removeValue(forKey: indexPath) {
                NativeArtworkImageLoader.shared.cancel(token)
            }
        }
    }
}
