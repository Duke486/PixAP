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

/// A cached, shortest-column-first masonry layout backed by Y-axis spatial buckets
/// (`500pt` per bucket) for O(1) visible-rect queries during 120Hz scrolling.
///
/// Sections that request a single column take the full available width and are
/// laid out vertically. All other sections use equal-width columns.
final class WaterfallLayout: UICollectionViewLayout {
    weak var delegate: WaterfallLayoutDelegate?

    var defaultColumns: Int = 2
    var columnSpacing: CGFloat = 10
    var rowSpacing: CGFloat = 10
    var sectionInsets: UIEdgeInsets = UIEdgeInsets(top: 10, left: 12, bottom: 16, right: 12)

    private static let bucketHeight: CGFloat = 500

    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var attributesByIndexPath: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var attributesByBucket: [[UICollectionViewLayoutAttributes]] = []
    private var cachedWidth: CGFloat = -1
    private var contentSize: CGSize = .zero
    private var cachedSectionItemCounts: [Int] = []
    private var cachedSectionColumnCounts: [Int] = []
    private var cachedSectionFullBleed: [Bool] = []
    private var cachedLastSectionColumnHeights: [CGFloat] = []
    private var cachedLastSectionTop: CGFloat = 0
    private var needsIncrementalValidation: Bool = false
    /// Tracks index paths being deleted in the current `performBatchUpdates` cycle so
    /// disappearing items fade/shrink cleanly without flicker while surviving items glide smoothly.
    private var deletingIndexPaths: Set<IndexPath> = []
    /// Opt-in gate set by data sources immediately before a pure tail `insertItems` batch update
    /// so prefix attributes are ONLY reused when guaranteed no earlier items were inserted,
    /// deleted, moved, or replaced.
    private var allowPureTailAppendOnce: Bool = false

    /// Marks the immediately following data-source count update as a pure tail append in the
    /// final section so `prepare()` can extend layout in O(ΔN) without rebuilding `0..<N`.
    func markNextUpdateAsPureTailAppend() {
        allowPureTailAppendOnce = true
    }

    override var collectionViewContentSize: CGSize { contentSize }

    override func prepare() {
        super.prepare()

        guard let collectionView else {
            resetLayoutCache(keepingCapacity: false)
            return
        }

        let width = collectionView.bounds.width
        let sectionCount = collectionView.numberOfSections

        if abs(cachedWidth - width) <= 0.5, !cachedAttributes.isEmpty {
            if !needsIncrementalValidation {
                allowPureTailAppendOnce = false
                return
            }
            let canTailAppend = allowPureTailAppendOnce
            allowPureTailAppendOnce = false
            needsIncrementalValidation = false
            if canTailAppend,
               tryIncrementalTailAppend(collectionView: collectionView, width: width, sectionCount: sectionCount) {
                return
            }
        }

        allowPureTailAppendOnce = false
        needsIncrementalValidation = false
        cachedWidth = width
        cachedAttributes.removeAll(keepingCapacity: true)
        attributesByIndexPath.removeAll(keepingCapacity: true)
        attributesByBucket.removeAll(keepingCapacity: true)
        cachedSectionItemCounts.removeAll(keepingCapacity: true)
        cachedSectionColumnCounts.removeAll(keepingCapacity: true)
        cachedSectionFullBleed.removeAll(keepingCapacity: true)
        cachedLastSectionColumnHeights.removeAll(keepingCapacity: true)
        cachedLastSectionTop = 0

        let availableWidth = max(0, width - sectionInsets.left - sectionInsets.right)
        var sectionOriginY: CGFloat = 0

        for section in 0..<sectionCount {
            let itemCount = collectionView.numberOfItems(inSection: section)
            let requestedColumns = delegate?.waterfallLayout(self, columnCountForSection: section) ?? 0
            let columnCount = max(1, requestedColumns > 0 ? requestedColumns : defaultColumns)
            let fullBleed = delegate?.waterfallLayout(self, spansFullWidthInSection: section) ?? false
            cachedSectionItemCounts.append(itemCount)
            cachedSectionColumnCounts.append(columnCount)
            cachedSectionFullBleed.append(fullBleed)
            guard itemCount > 0 else { continue }

            let sectionTop = sectionOriginY + sectionInsets.top

            if columnCount == 1 {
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
                    registerAttributes(attributes)
                    itemY += height + rowSpacing
                }
                if section == sectionCount - 1 {
                    cachedLastSectionTop = sectionTop
                    cachedLastSectionColumnHeights = [itemY]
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
                    registerAttributes(attributes)
                    columnHeights[column] += height + rowSpacing
                }

                if section == sectionCount - 1 {
                    cachedLastSectionTop = sectionTop
                    cachedLastSectionColumnHeights = columnHeights
                }
                let columnBottom = columnHeights.max() ?? sectionTop
                sectionOriginY = columnBottom - rowSpacing + sectionInsets.bottom
            }
        }

        contentSize = CGSize(width: width, height: max(0, sectionOriginY))
    }

    /// Fast O(ΔN) layout extension when pagination appends items to the tail of the final section
    /// without altering earlier sections, column counts, or container width.
    private func tryIncrementalTailAppend(
        collectionView: UICollectionView,
        width: CGFloat,
        sectionCount: Int
    ) -> Bool {
        guard sectionCount > 0,
              sectionCount == cachedSectionItemCounts.count,
              !cachedLastSectionColumnHeights.isEmpty else {
            return false
        }
        let lastSection = sectionCount - 1
        for sec in 0..<lastSection {
            guard collectionView.numberOfItems(inSection: sec) == cachedSectionItemCounts[sec] else {
                return false
            }
            let req = delegate?.waterfallLayout(self, columnCountForSection: sec) ?? 0
            let cols = max(1, req > 0 ? req : defaultColumns)
            let bleed = delegate?.waterfallLayout(self, spansFullWidthInSection: sec) ?? false
            guard cols == cachedSectionColumnCounts[sec], bleed == cachedSectionFullBleed[sec] else {
                return false
            }
        }

        let oldCount = cachedSectionItemCounts[lastSection]
        let newCount = collectionView.numberOfItems(inSection: lastSection)
        guard oldCount > 0, newCount > oldCount else { return false }

        let req = delegate?.waterfallLayout(self, columnCountForSection: lastSection) ?? 0
        let columnCount = max(1, req > 0 ? req : defaultColumns)
        let fullBleed = delegate?.waterfallLayout(self, spansFullWidthInSection: lastSection) ?? false
        guard columnCount == cachedSectionColumnCounts[lastSection],
              fullBleed == cachedSectionFullBleed[lastSection],
              cachedLastSectionColumnHeights.count == columnCount else {
            return false
        }

        let availableWidth = max(0, width - sectionInsets.left - sectionInsets.right)
        var columnHeights = cachedLastSectionColumnHeights

        if columnCount == 1 {
            let rowX = fullBleed ? 0 : sectionInsets.left
            let rowW = fullBleed ? width : availableWidth
            var itemY = columnHeights[0]
            for item in oldCount..<newCount {
                let indexPath = IndexPath(item: item, section: lastSection)
                let height = itemHeight(at: indexPath, width: rowW)
                let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                attributes.frame = CGRect(x: rowX, y: itemY, width: rowW, height: height)
                registerAttributes(attributes)
                itemY += height + rowSpacing
            }
            columnHeights[0] = itemY
            cachedLastSectionColumnHeights = columnHeights
            cachedSectionItemCounts[lastSection] = newCount
            contentSize = CGSize(width: width, height: max(0, itemY - rowSpacing + sectionInsets.bottom))
            return true
        } else {
            let totalSpacing = columnSpacing * CGFloat(columnCount - 1)
            let itemWidth = max(1, (availableWidth - totalSpacing) / CGFloat(columnCount))
            for item in oldCount..<newCount {
                let column = shortestColumn(in: columnHeights)
                let indexPath = IndexPath(item: item, section: lastSection)
                let height = itemHeight(at: indexPath, width: itemWidth)
                let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
                attributes.frame = CGRect(
                    x: sectionInsets.left + CGFloat(column) * (itemWidth + columnSpacing),
                    y: columnHeights[column],
                    width: itemWidth,
                    height: height
                )
                registerAttributes(attributes)
                columnHeights[column] += height + rowSpacing
            }
            cachedLastSectionColumnHeights = columnHeights
            cachedSectionItemCounts[lastSection] = newCount
            let columnBottom = columnHeights.max() ?? cachedLastSectionTop
            contentSize = CGSize(width: width, height: max(0, columnBottom - rowSpacing + sectionInsets.bottom))
            return true
        }
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard !attributesByBucket.isEmpty, !rect.isNull, !rect.isEmpty else {
            return []
        }
        if rect.isInfinite {
            return cachedAttributes
        }
        guard rect.minY.isFinite, rect.maxY.isFinite else {
            return cachedAttributes.filter { $0.frame.intersects(rect) }
        }
        let maxBucketIndex = attributesByBucket.count - 1
        let rawStart = Int(floor(rect.minY / Self.bucketHeight))
        let rawEnd = Int(floor(rect.maxY / Self.bucketHeight))
        guard rawEnd >= 0, rawStart <= maxBucketIndex else {
            return []
        }

        let startBucket = max(0, rawStart)
        let endBucket = min(maxBucketIndex, rawEnd)

        if startBucket == endBucket {
            return attributesByBucket[startBucket].filter { $0.frame.intersects(rect) }
        }

        var visible: [UICollectionViewLayoutAttributes] = []
        var seen = Set<ObjectIdentifier>()
        for bucketIndex in startBucket...endBucket {
            for attributes in attributesByBucket[bucketIndex] {
                guard attributes.frame.intersects(rect) else { continue }
                if seen.insert(ObjectIdentifier(attributes)).inserted {
                    visible.append(attributes)
                }
            }
        }
        return visible
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        attributesByIndexPath[indexPath]
    }

    override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
        super.prepare(forCollectionViewUpdates: updateItems)
        deletingIndexPaths.removeAll(keepingCapacity: true)
        for item in updateItems where item.updateAction == .delete {
            if let ip = item.indexPathBeforeUpdate {
                deletingIndexPaths.insert(ip)
            }
        }
    }

    override func finalizeCollectionViewUpdates() {
        super.finalizeCollectionViewUpdates()
        deletingIndexPaths.removeAll(keepingCapacity: true)
    }

    override func finalLayoutAttributesForDisappearingItem(
        at itemIndexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        guard let attrs = super.finalLayoutAttributesForDisappearingItem(at: itemIndexPath)?.copy()
            as? UICollectionViewLayoutAttributes else {
            return nil
        }
        if deletingIndexPaths.contains(itemIndexPath) {
            attrs.alpha = 0
            attrs.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }
        return attrs
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - cachedWidth) > 0.5
    }

    override func invalidateLayout() {
        resetLayoutCache(keepingCapacity: true)
        super.invalidateLayout()
    }

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        let currentWidth = collectionView?.bounds.width ?? -1
        let widthChanged = cachedWidth < 0 || abs(currentWidth - cachedWidth) > 0.5
        let hasInvalidatedItems = !(context.invalidatedItemIndexPaths?.isEmpty ?? true)
        if context.invalidateEverything
            || hasInvalidatedItems
            || widthChanged {
            resetLayoutCache(keepingCapacity: true)
        } else if context.invalidateDataSourceCounts {
            if allowPureTailAppendOnce {
                // Defer to prepare() so explicitly marked pure tail appends extend in O(ΔN).
                needsIncrementalValidation = true
            } else {
                // Any unmarked batch update (middle insert, delete, move, replace) rebuilds cleanly.
                resetLayoutCache(keepingCapacity: true)
            }
        }
        super.invalidateLayout(with: context)
    }

    private func resetLayoutCache(keepingCapacity: Bool) {
        cachedWidth = -1
        contentSize = .zero
        needsIncrementalValidation = false
        allowPureTailAppendOnce = false
        cachedAttributes.removeAll(keepingCapacity: keepingCapacity)
        attributesByIndexPath.removeAll(keepingCapacity: keepingCapacity)
        attributesByBucket.removeAll(keepingCapacity: keepingCapacity)
        cachedSectionItemCounts.removeAll(keepingCapacity: keepingCapacity)
        cachedSectionColumnCounts.removeAll(keepingCapacity: keepingCapacity)
        cachedSectionFullBleed.removeAll(keepingCapacity: keepingCapacity)
        cachedLastSectionColumnHeights.removeAll(keepingCapacity: keepingCapacity)
        cachedLastSectionTop = 0
    }

    private func registerAttributes(_ attributes: UICollectionViewLayoutAttributes) {
        cachedAttributes.append(attributes)
        attributesByIndexPath[attributes.indexPath] = attributes

        let frame = attributes.frame
        let startBucket = max(0, Int(floor(frame.minY / Self.bucketHeight)))
        let endBucket = max(startBucket, Int(floor(frame.maxY / Self.bucketHeight)))
        if endBucket >= attributesByBucket.count {
            let missing = endBucket - attributesByBucket.count + 1
            attributesByBucket.append(contentsOf: repeatElement([], count: missing))
        }
        for bucketIndex in startBucket...endBucket {
            attributesByBucket[bucketIndex].append(attributes)
        }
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
