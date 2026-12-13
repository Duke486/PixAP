import PixAPCore
import UIKit

// MARK: - Virtualized Long-Manga Media Pages Host (Zero-Constraint Viewport Pooling)

/// Frame-positioned recycled page slot used for long multi-page manga (> 8 pages)
/// so 50–200 page artworks mount only ~6–8 slots at a time with zero per-page Auto Layout overhead.
final class VirtualizedMediaPageSlotView: UIView {
    let imageView = UIImageView()
    let loadingBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let pill = UIView()
    private let pageLabel = UILabel()
    private var lastBadgeText: String = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemFill
        clipsToBounds = true
        isUserInteractionEnabled = true

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        loadingBar.isHidden = true
        addSubview(loadingBar)

        pill.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        pill.clipsToBounds = true
        pill.layer.cornerRadius = 11
        pill.layer.cornerCurve = .continuous
        pill.isUserInteractionEnabled = false
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        pageLabel.textColor = .white
        pill.addSubview(pageLabel)
        addSubview(pill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(pageIndex: Int, totalPages: Int) {
        tag = pageIndex
        imageView.tag = pageIndex
        let text = "\(pageIndex + 1) / \(totalPages)"
        if text != lastBadgeText {
            lastBadgeText = text
            pageLabel.text = text
            pageLabel.sizeToFit()
            setNeedsLayout()
        }
    }

    func resetForReuse() {
        imageView.layer.removeAllAnimations()
        imageView.image = nil
        imageView.alpha = 1
        backgroundColor = .tertiarySystemFill
        loadingBar.stopAnimating(animated: false)
        loadingBar.isHidden = true
        for subview in subviews where subview !== imageView && subview !== loadingBar && subview !== pill {
            subview.removeFromSuperview()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        imageView.frame = bounds
        loadingBar.frame = CGRect(x: (w - 96) * 0.5, y: (h - 3.5) * 0.5, width: 96, height: 3.5)
        let labelSize = pageLabel.bounds.size
        let pillW = ceil(labelSize.width) + 16
        let pillH = max(22, ceil(labelSize.height) + 8)
        pill.frame = CGRect(x: w - pillW - 10, y: h - pillH - 10, width: pillW, height: pillH)
        pill.layer.cornerRadius = pillH * 0.5
        pageLabel.frame = CGRect(
            x: (pillW - labelSize.width) * 0.5,
            y: (pillH - labelSize.height) * 0.5,
            width: labelSize.width,
            height: labelSize.height
        )
    }
}

/// Hosts all N page frames of a long manga (> 8 pages) using a single height constraint
/// and recycles a small pool of `VirtualizedMediaPageSlotView`s matching the active resident window.
final class VirtualizedMangaPagesHostView: UIView {
    private var pageRatios: [CGFloat] = []
    private(set) var pageFrames: [CGRect] = []
    private(set) var mountedSlots: [Int: VirtualizedMediaPageSlotView] = [:]
    private var recycledPool: [VirtualizedMediaPageSlotView] = []
    private var heightConstraint: NSLayoutConstraint!
    private var lastLaidOutWidth: CGFloat = 0
    private var showsBottomReflection = true

    let bottomReflectionView = UIImageView()
    var makeSlotGestures: ((VirtualizedMediaPageSlotView) -> Void)?
    var onLayoutWidthDidChange: (() -> Void)?

    var pageCount: Int {
        pageRatios.count
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        translatesAutoresizingMaskIntoConstraints = false

        bottomReflectionView.contentMode = .scaleToFill
        bottomReflectionView.clipsToBounds = false
        bottomReflectionView.isUserInteractionEnabled = false
        addSubview(bottomReflectionView)

        heightConstraint = heightAnchor.constraint(equalToConstant: 400)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var totalPagesHeight: CGFloat {
        pageFrames.last?.maxY ?? 0
    }

    func configure(ratios: [CGFloat], initialWidth: CGFloat, showsBottomReflection: Bool) {
        clearAllMountedSlots()
        self.pageRatios = ratios
        self.showsBottomReflection = showsBottomReflection
        bottomReflectionView.isHidden = !showsBottomReflection
        let safeW = max(120, initialWidth)
        recomputeFrames(forWidth: safeW)
    }

    func setShowsBottomReflection(_ show: Bool) {
        guard showsBottomReflection != show else { return }
        showsBottomReflection = show
        bottomReflectionView.isHidden = !show
        let targetH = totalPagesHeight + (show ? 42 : 0)
        if abs(heightConstraint.constant - targetH) > 0.5 {
            heightConstraint.constant = targetH
        }
    }

    func frameForPage(at index: Int) -> CGRect? {
        pageFrames.indices.contains(index) ? pageFrames[index] : nil
    }

    func ratioForPage(at index: Int) -> CGFloat? {
        pageRatios.indices.contains(index) ? pageRatios[index] : nil
    }

    /// Updates a single page's aspect ratio in O(N - index) arithmetic with zero Auto Layout constraint churn.
    func updateRatio(at index: Int, to ratio: CGFloat) -> (oldHeight: CGFloat, newHeight: CGFloat, oldMinY: CGFloat)? {
        guard pageRatios.indices.contains(index), pageFrames.indices.contains(index) else { return nil }
        let width = lastLaidOutWidth > 1 ? lastLaidOutWidth : max(120, bounds.width)
        let oldFrame = pageFrames[index]
        pageRatios[index] = ratio
        let newHeight = width * ratio
        var y = oldFrame.minY
        for i in index..<pageRatios.count {
            let h = width * pageRatios[i]
            pageFrames[i] = CGRect(x: 0, y: y, width: width, height: h)
            y += h
        }
        applyFramesToMountedSlots(width: width)
        return (oldFrame.height, newHeight, oldFrame.minY)
    }

    func syncMountedWindow(
        _ keepIndices: Set<Int>,
        onWillRecycle: (Int) -> Void,
        onDidMount: (Int, VirtualizedMediaPageSlotView) -> Void
    ) {
        let toRecycle = mountedSlots.keys.filter { !keepIndices.contains($0) }
        for idx in toRecycle {
            guard let slot = mountedSlots.removeValue(forKey: idx) else { continue }
            onWillRecycle(idx)
            slot.resetForReuse()
            slot.isHidden = true
            if recycledPool.count < 12 {
                recycledPool.append(slot)
            } else {
                slot.removeFromSuperview()
            }
        }

        let total = pageRatios.count
        for idx in keepIndices.sorted() where mountedSlots[idx] == nil {
            guard pageFrames.indices.contains(idx) else { continue }
            let slot: VirtualizedMediaPageSlotView
            if let reused = recycledPool.popLast() {
                slot = reused
                slot.isHidden = false
            } else {
                slot = VirtualizedMediaPageSlotView(frame: pageFrames[idx])
                makeSlotGestures?(slot)
                addSubview(slot)
            }
            slot.configure(pageIndex: idx, totalPages: total)
            slot.frame = pageFrames[idx]
            mountedSlots[idx] = slot
            onDidMount(idx, slot)
        }
        sendSubviewToBack(bottomReflectionView)
    }

    func clearAllMountedSlots() {
        for slot in mountedSlots.values {
            slot.resetForReuse()
            slot.removeFromSuperview()
        }
        mountedSlots.removeAll(keepingCapacity: true)
        for slot in recycledPool {
            slot.removeFromSuperview()
        }
        recycledPool.removeAll(keepingCapacity: true)
    }

    /// O(log N) binary search for visible page indices intersecting `[minY, maxY]` in local coordinates.
    func visiblePageRange(minY: CGFloat, maxY: CGFloat) -> ClosedRange<Int>? {
        let count = pageFrames.count
        guard count > 0 else { return nil }
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if pageFrames[mid].maxY < minY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let first = lo
        guard first < count, pageFrames[first].minY <= maxY else { return nil }
        lo = first
        hi = count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if pageFrames[mid].minY <= maxY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let last = max(first, lo - 1)
        return first...last
    }

    func pageIndexClosest(toY y: CGFloat) -> Int {
        let count = pageFrames.count
        guard count > 0 else { return 0 }
        if y <= pageFrames[0].minY { return 0 }
        if y >= pageFrames[count - 1].maxY { return count - 1 }
        var lo = 0
        var hi = count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let f = pageFrames[mid]
            if y < f.minY {
                hi = mid - 1
            } else if y > f.maxY {
                lo = mid + 1
            } else {
                return mid
            }
        }
        return min(max(0, lo), count - 1)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        if w > 1 && abs(w - lastLaidOutWidth) > 0.5 && !pageRatios.isEmpty {
            recomputeFrames(forWidth: w)
            onLayoutWidthDidChange?()
        }
    }

    private func recomputeFrames(forWidth width: CGFloat) {
        lastLaidOutWidth = width
        pageFrames.removeAll(keepingCapacity: true)
        pageFrames.reserveCapacity(pageRatios.count)
        var y: CGFloat = 0
        for ratio in pageRatios {
            let h = width * ratio
            pageFrames.append(CGRect(x: 0, y: y, width: width, height: h))
            y += h
        }
        applyFramesToMountedSlots(width: width)
    }

    private func applyFramesToMountedSlots(width: CGFloat) {
        let totalH = totalPagesHeight
        let targetH = totalH + (showsBottomReflection ? 42 : 0)
        if abs(heightConstraint.constant - targetH) > 0.5 {
            heightConstraint.constant = targetH
        }
        for (idx, slot) in mountedSlots where pageFrames.indices.contains(idx) {
            if slot.frame != pageFrames[idx] {
                slot.frame = pageFrames[idx]
            }
        }
        bottomReflectionView.frame = CGRect(x: 0, y: max(0, totalH - 2), width: width, height: 44)
        sendSubviewToBack(bottomReflectionView)
    }
}
