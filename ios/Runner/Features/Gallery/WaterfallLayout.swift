import UIKit

protocol WaterfallLayoutDelegate: AnyObject {
    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat
    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int
    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool
}

extension WaterfallLayoutDelegate {
    /// Return 0 to use `WaterfallLayout.defaultColumns`.
    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int { 0 }
    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool { false }
}

/// A cached, shortest-column-first masonry layout.
///
/// Sections that request a single column take the full available width and are
/// laid out vertically. All other sections use equal-width columns.
final class WaterfallLayout: UICollectionViewLayout {
    weak var delegate: WaterfallLayoutDelegate?

    var defaultColumns: Int = 2
    var columnSpacing: CGFloat = 10
    var rowSpacing: CGFloat = 10
    var sectionInsets: UIEdgeInsets = UIEdgeInsets(top: 10, left: 12, bottom: 16, right: 12)

    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var attributesByIndexPath: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var cachedWidth: CGFloat = -1
    private var contentSize: CGSize = .zero

    override var collectionViewContentSize: CGSize { contentSize }

    override func prepare() {
        super.prepare()

        guard let collectionView else {
            cachedAttributes.removeAll(keepingCapacity: false)
            attributesByIndexPath.removeAll(keepingCapacity: false)
            contentSize = .zero
            cachedWidth = -1
            return
        }

        let width = collectionView.bounds.width
        if cachedWidth == width, !cachedAttributes.isEmpty {
            return
        }

        cachedWidth = width
        cachedAttributes.removeAll(keepingCapacity: true)
        attributesByIndexPath.removeAll(keepingCapacity: true)

        let availableWidth = max(0, width - sectionInsets.left - sectionInsets.right)
        var sectionOriginY: CGFloat = 0

        for section in 0..<collectionView.numberOfSections {
            let itemCount = collectionView.numberOfItems(inSection: section)
            guard itemCount > 0 else { continue }

            let requestedColumns = delegate?.waterfallLayout(self, columnCountForSection: section) ?? 0
            let columnCount = max(1, requestedColumns > 0 ? requestedColumns : defaultColumns)
            let sectionTop = sectionOriginY + sectionInsets.top

            if columnCount == 1 {
                let fullBleed = delegate?.waterfallLayout(self, spansFullWidthInSection: section) ?? false
                let rowX = fullBleed ? 0 : sectionInsets.left
                let rowW = fullBleed ? width : availableWidth
                var itemY = sectionTop
                for item in 0..<itemCount {
                    let indexPath = IndexPath(item: item, section: section)
                    let height = itemHeight(at: indexPath, width: rowW)
                    let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                    attributes.frame = CGRect(
                        x: rowX,
                        y: itemY,
                        width: rowW,
                        height: height
                    )
                    cachedAttributes.append(attributes)
                    attributesByIndexPath[indexPath] = attributes
                    itemY += height + rowSpacing
                }
                sectionOriginY = itemY - rowSpacing + sectionInsets.bottom
            } else {
                let totalSpacing = columnSpacing * CGFloat(columnCount - 1)
                let itemWidth = max(1, (availableWidth - totalSpacing) / CGFloat(columnCount))
                var columnHeights = Array(repeating: sectionTop, count: columnCount)

                for item in 0..<itemCount {
                    let column = shortestColumn(in: columnHeights)
                    let indexPath = IndexPath(item: item, section: section)
                    let height = itemHeight(at: indexPath, width: itemWidth)
                    let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                    attributes.frame = CGRect(
                        x: sectionInsets.left + CGFloat(column) * (itemWidth + columnSpacing),
                        y: columnHeights[column],
                        width: itemWidth,
                        height: height
                    )
                    cachedAttributes.append(attributes)
                    attributesByIndexPath[indexPath] = attributes
                    columnHeights[column] += height + rowSpacing
                }

                let columnBottom = columnHeights.max() ?? sectionTop
                sectionOriginY = columnBottom - rowSpacing + sectionInsets.bottom
            }
        }

        contentSize = CGSize(width: width, height: max(0, sectionOriginY))
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        cachedAttributes.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        attributesByIndexPath[indexPath]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - cachedWidth) > 0.5
    }

    override func invalidateLayout() {
        cachedWidth = -1
        contentSize = .zero
        cachedAttributes.removeAll(keepingCapacity: false)
        attributesByIndexPath.removeAll(keepingCapacity: false)
        super.invalidateLayout()
    }

    private func itemHeight(at indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard let height = delegate?.waterfallLayout(self, heightForItemAt: indexPath, width: width),
              height.isFinite else {
            return max(1, width * 1.25)
        }
        return max(1, height)
    }

    private func shortestColumn(in heights: [CGFloat]) -> Int {
        var shortest = 0
        for index in heights.indices.dropFirst() where heights[index] < heights[shortest] {
            shortest = index
        }
        return shortest
    }
}
