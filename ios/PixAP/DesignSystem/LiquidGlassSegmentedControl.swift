import UIKit

/// ============================================================================
/// 视觉设计铁律（用户明确要求，严禁未来任何会话擅自修改或降级）：
///
/// 1. 全项目所有悬浮分页器 / 分段切换器（速览、搜索结果、排行、画师主页等）
///    必须使用本组件 `LiquidGlassSegmentedControl`，呈现【单层真液态玻璃】：
///    - 外层仅一层 `UIGlassEffect(style: .regular)` 光学折射胶囊；
///    - 内部无第二层灰色底轨，选中态为精致的高亮胶囊；
///    - 手指按压 / 拖动时弹出真正的 `UIGlassEffect(style: .clear)` 交互折射镜头并连续跟随。
/// 2. 严禁替换回裸 `UISegmentedControl`（在内容区会退化为无折射的平面灰底样式）。
/// 3. 严禁把自带灰底的 `UISegmentedControl` 再套进一层 `UIGlassEffect` 胶囊，
///    那会导致丑陋的“双重包裹液态玻璃”。
/// ============================================================================
final class LiquidGlassSegmentedControl: UIControl {
    var apportionsSegmentWidthsByContent: Bool = true {
        didSet {
            guard apportionsSegmentWidthsByContent != oldValue else { return }
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var horizontalItemPadding: CGFloat = 14 {
        didSet {
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var preferredControlHeight: CGFloat = 38 {
        didSet {
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var titleFont: UIFont = .systemFont(ofSize: 14, weight: .medium) {
        didSet {
            updateLabelStyles()
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var selectedTitleFont: UIFont = .systemFont(ofSize: 14, weight: .semibold) {
        didSet {
            updateLabelStyles()
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    private(set) var titles: [String] = []

    var numberOfSegments: Int { titles.count }

    var selectedSegmentIndex: Int {
        get { _selectedIndex }
        set { setSelectedIndex(newValue, animated: false) }
    }

    private var _selectedIndex: Int = UISegmentedControl.noSegment
    private let glassContainer: UIVisualEffectView
    private let trackGlassView: UIVisualEffectView
    private let restingThumbView = UIView()
    private let activeGlassLens: UIVisualEffectView
    private var titleLabels: [UILabel] = []
    private var segmentFrames: [CGRect] = []

    private let feedback = UISelectionFeedbackGenerator()
    private var isFingerDown = false
    private var dragCenterX: CGFloat?
    private var trackedIndex: Int = UISegmentedControl.noSegment

    private let trackInset: CGFloat = 3.5

    init(items: [String] = []) {
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 8
        self.glassContainer = UIVisualEffectView(effect: containerEffect)

        let trackEffect = UIGlassEffect(style: .regular)
        trackEffect.isInteractive = true
        self.trackGlassView = UIVisualEffectView(effect: trackEffect)

        let lensEffect = UIGlassEffect(style: .clear)
        lensEffect.isInteractive = true
        self.activeGlassLens = UIVisualEffectView(effect: lensEffect)

        super.init(frame: .zero)
        buildHierarchy()
        if !items.isEmpty {
            configure(titles: items, selectedIndex: 0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(items:)")
    }

    // MARK: - Public UISegmentedControl-compatible API

    func configure(titles newTitles: [String], selectedIndex: Int = 0) {
        titles = newTitles
        rebuildLabels()
        if newTitles.isEmpty {
            _selectedIndex = UISegmentedControl.noSegment
        } else {
            _selectedIndex = min(max(0, selectedIndex), newTitles.count - 1)
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        layoutIfNeeded()
        updateVisualState(animated: false)
    }

    func removeAllSegments() {
        titles = []
        rebuildLabels()
        _selectedIndex = UISegmentedControl.noSegment
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func insertSegment(withTitle title: String, at segment: Int, animated: Bool) {
        let idx = min(max(0, segment), titles.count)
        titles.insert(title, at: idx)
        rebuildLabels()
        if _selectedIndex >= idx && _selectedIndex != UISegmentedControl.noSegment {
            _selectedIndex += 1
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        if animated {
            UIView.animate(springDuration: 0.25, bounce: 0.08) {
                self.layoutIfNeeded()
            }
        }
    }

    func titleForSegment(at segment: Int) -> String? {
        titles.indices.contains(segment) ? titles[segment] : nil
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        guard !titles.isEmpty else {
            _selectedIndex = UISegmentedControl.noSegment
            updateVisualState(animated: false)
            return
        }
        let clamped = index == UISegmentedControl.noSegment
            ? UISegmentedControl.noSegment
            : min(max(0, index), titles.count - 1)
        guard clamped != _selectedIndex else { return }
        _selectedIndex = clamped
        updateVisualState(animated: animated)
    }

    func segmentMidX(at index: Int) -> CGFloat? {
        layoutIfNeeded()
        guard segmentFrames.indices.contains(index) else { return nil }
        return segmentFrames[index].midX
    }

    // MARK: - Hierarchy & Sizing

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false
        isExclusiveTouch = true

        glassContainer.isUserInteractionEnabled = false
        glassContainer.clipsToBounds = false
        addSubview(glassContainer)

        trackGlassView.cornerConfiguration = .capsule()
        trackGlassView.isUserInteractionEnabled = false
        trackGlassView.clipsToBounds = false
        glassContainer.contentView.addSubview(trackGlassView)

        restingThumbView.layer.cornerCurve = .continuous
        restingThumbView.isUserInteractionEnabled = false
        restingThumbView.layer.shadowColor = UIColor.black.cgColor
        restingThumbView.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        restingThumbView.layer.shadowRadius = 4
        trackGlassView.contentView.addSubview(restingThumbView)

        activeGlassLens.cornerConfiguration = .capsule()
        activeGlassLens.isUserInteractionEnabled = false
        activeGlassLens.alpha = 0
        activeGlassLens.layer.shadowColor = UIColor.black.cgColor
        activeGlassLens.layer.shadowOpacity = 0.14
        activeGlassLens.layer.shadowRadius = 10
        activeGlassLens.layer.shadowOffset = CGSize(width: 0, height: 3)
        glassContainer.contentView.addSubview(activeGlassLens)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateRestingThumbAppearance()
            self.updateLabelStyles()
        }
        updateRestingThumbAppearance()
    }

    private func rebuildLabels() {
        titleLabels.forEach { $0.removeFromSuperview() }
        titleLabels = titles.map { text in
            let label = UILabel()
            label.text = text
            label.textAlignment = .center
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.isUserInteractionEnabled = false
            trackGlassView.contentView.addSubview(label)
            return label
        }
        updateLabelStyles()
    }

    private func naturalSegmentWidths() -> [CGFloat] {
        guard !titles.isEmpty else { return [] }
        let measured = titles.map { title -> CGFloat in
            let w = ceil((title as NSString).size(withAttributes: [.font: selectedTitleFont]).width)
            return max(44, w + horizontalItemPadding * 2)
        }
        if apportionsSegmentWidthsByContent {
            return measured
        }
        let maxW = measured.max() ?? 56
        return Array(repeating: maxW, count: titles.count)
    }

    override var intrinsicContentSize: CGSize {
        let widths = naturalSegmentWidths()
        let total = widths.reduce(0, +) + trackInset * 2
        return CGSize(width: max(total, 64), height: preferredControlHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassContainer.frame = bounds
        trackGlassView.frame = bounds

        guard !titles.isEmpty, bounds.width > trackInset * 2, bounds.height > trackInset * 2 else {
            segmentFrames = []
            restingThumbView.isHidden = true
            return
        }

        let innerW = bounds.width - trackInset * 2
        let innerH = bounds.height - trackInset * 2
        let natural = naturalSegmentWidths()
        let naturalTotal = max(1, natural.reduce(0, +))

        var x = trackInset
        var frames: [CGRect] = []
        for (i, w) in natural.enumerated() {
            let segW: CGFloat
            if apportionsSegmentWidthsByContent {
                segW = (i == natural.count - 1) ? (bounds.width - trackInset - x) : round(innerW * (w / naturalTotal))
            } else {
                segW = (i == natural.count - 1) ? (bounds.width - trackInset - x) : round(innerW / CGFloat(natural.count))
            }
            let rect = CGRect(x: x, y: trackInset, width: max(1, segW), height: innerH)
            frames.append(rect)
            if i < titleLabels.count {
                titleLabels[i].frame = rect.insetBy(dx: 4, dy: 0)
            }
            x += segW
        }
        segmentFrames = frames

        if !isFingerDown {
            applyThumbGeometry(forIndex: _selectedIndex)
        }
    }

    private func updateRestingThumbAppearance() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        if isDark {
            restingThumbView.backgroundColor = UIColor.white.withAlphaComponent(0.20)
            restingThumbView.layer.shadowOpacity = 0.24
        } else {
            restingThumbView.backgroundColor = UIColor.white.withAlphaComponent(0.88)
            restingThumbView.layer.shadowOpacity = 0.10
        }
    }

    private func updateLabelStyles() {
        let activeIdx = isFingerDown ? trackedIndex : _selectedIndex
        for (i, label) in titleLabels.enumerated() {
            let selected = (i == activeIdx)
            label.font = selected ? selectedTitleFont : titleFont
            label.textColor = selected ? .label : UIColor.label.withAlphaComponent(0.76)
        }
    }

    private func applyThumbGeometry(forIndex index: Int) {
        guard segmentFrames.indices.contains(index) else {
            restingThumbView.isHidden = true
            return
        }
        let target = segmentFrames[index]
        restingThumbView.isHidden = false
        restingThumbView.frame = target
        restingThumbView.layer.cornerRadius = target.height / 2
    }

    private func updateVisualState(animated: Bool) {
        updateRestingThumbAppearance()
        let changes = {
            self.updateLabelStyles()
            self.applyThumbGeometry(forIndex: self._selectedIndex)
            self.restingThumbView.alpha = self.isFingerDown ? 0 : 1
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.30, bounce: 0.14, animations: changes)
        } else {
            changes()
        }
    }

    // MARK: - Interactive Liquid Glass Touch & Drag Tracking

    private func segmentIndex(forX x: CGFloat) -> Int {
        guard !segmentFrames.isEmpty else { return UISegmentedControl.noSegment }
        for (i, rect) in segmentFrames.enumerated() {
            if x >= rect.minX && x <= rect.maxX {
                return i
            }
        }
        if x < segmentFrames[0].minX { return 0 }
        return segmentFrames.count - 1
    }

    private func updateLensFrame(centerX: CGFloat, referenceIndex: Int) {
        guard segmentFrames.indices.contains(referenceIndex) else { return }
        let ref = segmentFrames[referenceIndex]
        let lensW = ref.width + 6
        let lensH = bounds.height + 4
        let minCenter = trackInset + ref.width / 2
        let maxCenter = bounds.width - trackInset - ref.width / 2
        let clampedX = min(max(centerX, minCenter), maxCenter)
        activeGlassLens.frame = CGRect(
            x: clampedX - lensW / 2,
            y: (bounds.height - lensH) / 2,
            width: lensW,
            height: lensH
        )
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard !segmentFrames.isEmpty else { return false }
        feedback.prepare()
        let pt = touch.location(in: self)
        let idx = segmentIndex(forX: pt.x)
        guard idx != UISegmentedControl.noSegment else { return false }

        isFingerDown = true
        trackedIndex = idx
        dragCenterX = segmentFrames[idx].midX

        updateLensFrame(centerX: segmentFrames[idx].midX, referenceIndex: idx)
        activeGlassLens.transform = CGAffineTransform(scaleX: 0.94, y: 0.92)
        UIView.animate(springDuration: 0.24, bounce: 0.18, options: [.allowUserInteraction]) {
            self.activeGlassLens.alpha = 1
            self.activeGlassLens.transform = .identity
            self.restingThumbView.alpha = 0
            self.updateLabelStyles()
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isFingerDown, !segmentFrames.isEmpty else { return false }
        let pt = touch.location(in: self)
        let idx = segmentIndex(forX: pt.x)
        if idx != UISegmentedControl.noSegment && idx != trackedIndex {
            trackedIndex = idx
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
            updateLabelStyles()
        }
        let refIdx = trackedIndex != UISegmentedControl.noSegment ? trackedIndex : max(0, _selectedIndex)
        UIView.animate(springDuration: 0.18, bounce: 0.08, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.updateLensFrame(centerX: pt.x, referenceIndex: refIdx)
        }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        finishTracking(commit: true)
    }

    override func cancelTracking(with event: UIEvent?) {
        finishTracking(commit: false)
    }

    private func finishTracking(commit: Bool) {
        guard isFingerDown else { return }
        let targetIndex = (commit && trackedIndex != UISegmentedControl.noSegment) ? trackedIndex : _selectedIndex
        let changed = commit && targetIndex != _selectedIndex && targetIndex != UISegmentedControl.noSegment
        if changed {
            _selectedIndex = targetIndex
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
        }

        isFingerDown = false
        trackedIndex = UISegmentedControl.noSegment

        UIView.animate(springDuration: 0.30, bounce: 0.16, options: [.allowUserInteraction]) {
            if self.segmentFrames.indices.contains(targetIndex) {
                self.updateLensFrame(centerX: self.segmentFrames[targetIndex].midX, referenceIndex: targetIndex)
            }
            self.activeGlassLens.alpha = 0
            self.restingThumbView.alpha = 1
            self.applyThumbGeometry(forIndex: self._selectedIndex)
            self.updateLabelStyles()
        }

        if changed {
            sendActions(for: .valueChanged)
        }
    }
}
