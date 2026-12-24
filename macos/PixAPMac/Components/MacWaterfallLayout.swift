import AppKit
import PixAPCore

/// Data provider for `MacWaterfallLayout` item proportions and adaptive column configuration.
@MainActor
protocol MacWaterfallLayoutDelegate: AnyObject {
    /// Returns raw `width / height` ratio for the item at `indexPath`.
    func waterfallLayout(_ layout: MacWaterfallLayout, aspectRatioForItemAt indexPath: IndexPath) -> CGFloat
}

/// Balanced shortest-column masonry `NSCollectionViewLayout` for macOS 26+.
///
/// Features:
/// - Adaptive 2–6 columns via `AppSettingsStore.resolveEffectiveColumns`
/// - Optional full-width supplementary header (`NSCollectionView.elementKindSectionHeader`)
/// - Optional bottom loading footer (`NSCollectionView.elementKindSectionFooter`)
/// - Y-axis spatial buckets (`500pt`) for O(1) visible-rect queries during 120Hz scrolling
/// - Explicit opt-in O(ΔN) pure tail-append layout extension
final class MacWaterfallLayout: NSCollectionViewLayout {
    static let minAspectRatio: CGFloat = 0.52
    static let maxAspectRatio: CGFloat = 2.2
    static let defaultMetadataBarHeight: CGFloat = 44

    weak var delegate: MacWaterfallLayoutDelegate?

    var headerHeight: CGFloat = 0 {
        didSet {
            if abs(oldValue - headerHeight) > 0.5 {
                forceFullRebuild = true
                invalidateLayout()
            }
        }
    }

    var footerHeight: CGFloat = 0 {
        didSet {
            if abs(oldValue - footerHeight) > 0.5 {
                forceFullRebuild = true
                invalidateLayout()
            }
        }
    }

    var columnSpacing: CGFloat = MacLayoutTokens.gridSpacing
    var rowSpacing: CGFloat = MacLayoutTokens.gridSpacing
    var sectionInsets = NSEdgeInsets(top: MacLayoutTokens.gridTopInset, left: MacLayoutTokens.pageSideInset, bottom: 20, right: MacLayoutTokens.pageSideInset)
    var metadataBarHeight: CGFloat = MacWaterfallLayout.defaultMetadataBarHeight

    var adaptColumns: Bool = true
    var fixedColumnCount: Int = 4

    private static let bucketHeight: CGFloat = 500

    private var cachedItemAttributes: [NSCollectionViewLayoutAttributes] = []
    private var headerAttributes: NSCollectionViewLayoutAttributes?
    private var footerAttributes: NSCollectionViewLayoutAttributes?
    private var attributesByBucket: [[NSCollectionViewLayoutAttributes]] = []

    private var cachedWidth: CGFloat = -1
    private var cachedColumnCount: Int = 0
    private var cachedItemWidth: CGFloat = 0
    private var cachedItemCount: Int = 0
    private var cachedColumnHeights: [CGFloat] = []
    private var contentSize: NSSize = .zero

    private var forceFullRebuild: Bool = true
    /// Opt-in gate set by `MacWaterfallCollectionView` immediately before an explicit
    /// tail `insertItems(at:)` batch update once prefix equality is verified.
    private var allowPureTailAppendOnce: Bool = false

    func markNextUpdateAsPureTailAppend() {
        allowPureTailAppendOnce = true
    }

    func invalidateFullLayout() {
        forceFullRebuild = true
        allowPureTailAppendOnce = false
        invalidateLayout()
    }

    override var collectionViewContentSize: NSSize {
        contentSize
    }

    override func prepare() {
        super.prepare()

        guard let collectionView else {
            resetCache()
            return
        }

        let width = max(1, collectionView.bounds.width)
        let itemCount = collectionView.numberOfSections > 0 ? collectionView.numberOfItems(inSection: 0) : 0
        let columnCount = AppSettingsStore.resolveEffectiveColumns(
            isMac: true,
            isPad: true,
            isLandscape: true,
            containerWidth: Double(width),
            adapt: adaptColumns,
            fixedCount: fixedColumnCount
        )

        let widthUnchanged = abs(cachedWidth - width) <= 0.5
        let columnsUnchanged = cachedColumnCount == columnCount

        if !forceFullRebuild,
           widthUnchanged,
           columnsUnchanged,
           cachedItemCount == itemCount,
           (!cachedItemAttributes.isEmpty || headerAttributes != nil || itemCount == 0) {
            allowPureTailAppendOnce = false
            return
        }

        if !forceFullRebuild,
           allowPureTailAppendOnce,
           widthUnchanged,
           columnsUnchanged,
           itemCount > cachedItemCount,
           cachedItemCount > 0,
           cachedColumnHeights.count == columnCount {
            allowPureTailAppendOnce = false
            appendItemsIncrementally(from: cachedItemCount, to: itemCount, width: width)
            return
        }

        allowPureTailAppendOnce = false
        forceFullRebuild = false
        rebuildAll(width: width, itemCount: itemCount, columnCount: columnCount)
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - cachedWidth) > 0.5
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard !attributesByBucket.isEmpty else {
            var fallback: [NSCollectionViewLayoutAttributes] = []
            if let headerAttributes, headerAttributes.frame.intersects(rect) {
                fallback.append(headerAttributes)
            }
            if let footerAttributes, footerAttributes.frame.intersects(rect) {
                fallback.append(footerAttributes)
            }
            return fallback
        }

        let startBucket = max(0, Int(floor(rect.minY / Self.bucketHeight)))
        let endBucket = min(attributesByBucket.count - 1, max(startBucket, Int(floor(rect.maxY / Self.bucketHeight))))

        var result: [NSCollectionViewLayoutAttributes] = []
        result.reserveCapacity(32)
        var seenItems = Set<Int>()
        var addedHeader = false
        var addedFooter = false

        if startBucket <= endBucket {
            for bucket in startBucket...endBucket {
                for attrs in attributesByBucket[bucket] where attrs.frame.intersects(rect) {
                    switch attrs.representedElementCategory {
                    case .item:
                        if let ip = attrs.indexPath, seenItems.insert(ip.item).inserted {
                            result.append(attrs)
                        }
                    case .supplementaryView:
                        if attrs.representedElementKind == NSCollectionView.elementKindSectionHeader {
                            if !addedHeader {
                                addedHeader = true
                                result.append(attrs)
                            }
                        } else if attrs.representedElementKind == NSCollectionView.elementKindSectionFooter {
                            if !addedFooter {
                                addedFooter = true
                                result.append(attrs)
                            }
                        }
                    default:
                        break
                    }
                }
            }
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section == 0, cachedItemAttributes.indices.contains(indexPath.item) else {
            return nil
        }
        return cachedItemAttributes[indexPath.item]
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: NSCollectionView.SupplementaryElementKind,
        at indexPath: IndexPath
    ) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section == 0, indexPath.item == 0 else { return nil }
        if elementKind == NSCollectionView.elementKindSectionHeader {
            return headerAttributes
        }
        if elementKind == NSCollectionView.elementKindSectionFooter {
            return footerAttributes
        }
        return nil
    }

    // MARK: - Private Layout Computation

    private func resetCache() {
        cachedItemAttributes.removeAll(keepingCapacity: false)
        headerAttributes = nil
        footerAttributes = nil
        attributesByBucket.removeAll(keepingCapacity: false)
        cachedColumnHeights.removeAll(keepingCapacity: false)
        cachedWidth = -1
        cachedColumnCount = 0
        cachedItemWidth = 0
        cachedItemCount = 0
        contentSize = .zero
        forceFullRebuild = true
        allowPureTailAppendOnce = false
    }

    private func rebuildAll(width: CGFloat, itemCount: Int, columnCount: Int) {
        cachedWidth = width
        cachedColumnCount = columnCount
        cachedItemCount = itemCount
        cachedItemAttributes.removeAll(keepingCapacity: true)
        cachedItemAttributes.reserveCapacity(itemCount)
        attributesByBucket.removeAll(keepingCapacity: true)
        headerAttributes = nil
        footerAttributes = nil

        var itemsTopY: CGFloat = sectionInsets.top

        if headerHeight > 0.5 {
            let header = NSCollectionViewLayoutAttributes(
                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                with: IndexPath(item: 0, section: 0)
            )
            header.frame = NSRect(x: 0, y: 0, width: width, height: ceil(headerHeight))
            header.zIndex = 1
            headerAttributes = header
            registerInBuckets(header)
            itemsTopY = ceil(headerHeight) + sectionInsets.top
        }

        let availableWidth = max(1, width - sectionInsets.left - sectionInsets.right)
        let totalSpacing = columnSpacing * CGFloat(max(0, columnCount - 1))
        let itemWidth = max(1, floor((availableWidth - totalSpacing) / CGFloat(max(1, columnCount))))
        cachedItemWidth = itemWidth

        var columnHeights = Array(repeating: itemsTopY, count: max(1, columnCount))

        for item in 0..<itemCount {
            let indexPath = IndexPath(item: item, section: 0)
            let column = shortestColumnIndex(in: columnHeights)
            let itemHeight = computeItemHeight(at: indexPath, itemWidth: itemWidth)

            let x = sectionInsets.left + CGFloat(column) * (itemWidth + columnSpacing)
            let y = columnHeights[column]

            let attrs = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attrs.frame = NSRect(x: x, y: y, width: itemWidth, height: itemHeight)
            cachedItemAttributes.append(attrs)
            registerInBuckets(attrs)

            columnHeights[column] = y + itemHeight + rowSpacing
        }

        cachedColumnHeights = columnHeights
        updateFooterAndContentSize(width: width, itemsTopY: itemsTopY)
    }

    private func appendItemsIncrementally(from startIndex: Int, to newCount: Int, width: CGFloat) {
        let itemWidth = cachedItemWidth
        var columnHeights = cachedColumnHeights

        if let oldFooter = footerAttributes {
            removeFromBuckets(oldFooter)
            footerAttributes = nil
        }

        cachedItemAttributes.reserveCapacity(newCount)
        for item in startIndex..<newCount {
            let indexPath = IndexPath(item: item, section: 0)
            let column = shortestColumnIndex(in: columnHeights)
            let itemHeight = computeItemHeight(at: indexPath, itemWidth: itemWidth)

            let x = sectionInsets.left + CGFloat(column) * (itemWidth + columnSpacing)
            let y = columnHeights[column]

            let attrs = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attrs.frame = NSRect(x: x, y: y, width: itemWidth, height: itemHeight)
            cachedItemAttributes.append(attrs)
            registerInBuckets(attrs)

            columnHeights[column] = y + itemHeight + rowSpacing
        }

        cachedColumnHeights = columnHeights
        cachedItemCount = newCount
        let itemsTopY = (headerHeight > 0.5 ? ceil(headerHeight) : 0) + sectionInsets.top
        updateFooterAndContentSize(width: width, itemsTopY: itemsTopY)
    }

    private func updateFooterAndContentSize(width: CGFloat, itemsTopY: CGFloat) {
        let maxColumnY: CGFloat
        if cachedItemCount > 0, let tallest = cachedColumnHeights.max() {
            maxColumnY = max(itemsTopY, tallest - rowSpacing)
        } else {
            maxColumnY = headerHeight > 0.5 ? ceil(headerHeight) : 0
        }

        var totalHeight = maxColumnY + sectionInsets.bottom

        if footerHeight > 0.5 {
            let footer = NSCollectionViewLayoutAttributes(
                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionFooter,
                with: IndexPath(item: 0, section: 0)
            )
            footer.frame = NSRect(x: 0, y: maxColumnY + 8, width: width, height: ceil(footerHeight))
            footerAttributes = footer
            registerInBuckets(footer)
            totalHeight = footer.frame.maxY + sectionInsets.bottom
        }

        contentSize = NSSize(width: width, height: max(1, totalHeight))
    }

    private func computeItemHeight(at indexPath: IndexPath, itemWidth: CGFloat) -> CGFloat {
        let rawRatio = delegate?.waterfallLayout(self, aspectRatioForItemAt: indexPath) ?? 0.8
        let validRatio = (rawRatio.isFinite && rawRatio > 0.01) ? rawRatio : 0.8
        let clampedRatio = min(Self.maxAspectRatio, max(Self.minAspectRatio, validRatio))
        let imageHeight = floor(itemWidth / clampedRatio)
        return imageHeight + metadataBarHeight
    }

    private func shortestColumnIndex(in heights: [CGFloat]) -> Int {
        var bestIndex = 0
        var bestHeight = heights[0]
        for idx in 1..<heights.count {
            if heights[idx] < bestHeight - 0.5 {
                bestHeight = heights[idx]
                bestIndex = idx
            }
        }
        return bestIndex
    }

    private func registerInBuckets(_ attrs: NSCollectionViewLayoutAttributes) {
        let startBucket = max(0, Int(floor(attrs.frame.minY / Self.bucketHeight)))
        let endBucket = max(startBucket, Int(floor(attrs.frame.maxY / Self.bucketHeight)))
        if endBucket >= attributesByBucket.count {
            attributesByBucket.append(
                contentsOf: repeatElement([], count: endBucket - attributesByBucket.count + 1)
            )
        }
        for bucket in startBucket...endBucket {
            attributesByBucket[bucket].append(attrs)
        }
    }

    private func removeFromBuckets(_ target: NSCollectionViewLayoutAttributes) {
        let startBucket = max(0, Int(floor(target.frame.minY / Self.bucketHeight)))
        let endBucket = min(
            attributesByBucket.count - 1,
            max(startBucket, Int(floor(target.frame.maxY / Self.bucketHeight)))
        )
        guard startBucket <= endBucket else { return }
        for bucket in startBucket...endBucket {
            attributesByBucket[bucket].removeAll { $0 === target }
        }
    }
}
