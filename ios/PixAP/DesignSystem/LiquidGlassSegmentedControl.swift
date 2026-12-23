import SwiftUI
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
    private final class SegmentAccessibilityElement: UIAccessibilityElement {
        let segmentIndex: Int
        weak var control: LiquidGlassSegmentedControl?

        init(accessibilityContainer container: LiquidGlassSegmentedControl, segmentIndex: Int) {
            self.segmentIndex = segmentIndex
            self.control = container
            super.init(accessibilityContainer: container)
        }

        override func accessibilityActivate() -> Bool {
            guard let control else { return false }
            return control.activateSegmentFromAccessibility(at: segmentIndex)
        }
    }

    var apportionsSegmentWidthsByContent: Bool = true {
        didSet {
            guard apportionsSegmentWidthsByContent != oldValue else { return }
            cachedNaturalWidths = nil
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var horizontalItemPadding: CGFloat = 14 {
        didSet {
            guard horizontalItemPadding != oldValue else { return }
            cachedNaturalWidths = nil
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var preferredControlHeight: CGFloat = PixAPLayoutTokens.segmentHeightStandalone {
        didSet {
            guard preferredControlHeight != oldValue else { return }
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var titleFont: UIFont = .systemFont(ofSize: 14, weight: .medium) {
        didSet {
            cachedNaturalWidths = nil
            updateLabelStyles()
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    var selectedTitleFont: UIFont = .systemFont(ofSize: 14, weight: .semibold) {
        didSet {
            cachedNaturalWidths = nil
            updateLabelStyles()
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    /// Tones down high-contrast glass specular reflection and resting thumb glare while
    /// strictly preserving single-layer `UIGlassEffect(style: .regular)`.
    var subtleGlassStyle: Bool = false {
        didSet {
            guard subtleGlassStyle != oldValue else { return }
            updateRestingThumbAppearance()
        }
    }

    private var cachedNaturalWidths: [CGFloat]?
    private var lastRestingThumbShadowBounds: CGRect = .zero
    private var lastActiveLensShadowBounds: CGRect = .zero
    private var lastLayoutBoundsSize: CGSize = .zero
    private var isInteractiveSwipeActive = false

    private(set) var titles: [String] = []

    var numberOfSegments: Int { titles.count }

    var selectedSegmentIndex: Int {
        get { _selectedIndex }
        set { setSelectedIndex(newValue, animated: false) }
    }

    override var isEnabled: Bool {
        didSet {
            syncAccessibilityElements()
        }
    }

    private var _selectedIndex: Int = UISegmentedControl.noSegment
    private let glassContainer: UIVisualEffectView
    private let trackGlassView: UIVisualEffectView
    #if targetEnvironment(macCatalyst)
    private let macHoverPillView = UIView()
    private var macHoveredIndex: Int?
    #endif
    private let restingThumbView = UIView()
    private let activeGlassLens: UIVisualEffectView
    private var titleLabels: [UILabel] = []
    private var segmentFrames: [CGRect] = []
    private var segmentAccessibilityElements: [SegmentAccessibilityElement] = []

    private let feedback = UISelectionFeedbackGenerator()
    private var isFingerDown = false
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
        #if targetEnvironment(macCatalyst)
        addInteraction(UIPointerInteraction(delegate: self))
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleMacHover(_:)))
        addGestureRecognizer(hover)
        #endif
        if !items.isEmpty {
            configure(titles: items, selectedIndex: 0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(items:)")
    }

    // MARK: - Accessibility (VoiceOver)

    override var accessibilityElements: [Any]? {
        get {
            guard !titles.isEmpty else { return [] }
            if segmentAccessibilityElements.count != titles.count {
                rebuildAccessibilityElements()
            }
            syncAccessibilityElements()
            return segmentAccessibilityElements
        }
        set {
            // Dynamically managed from `titles` and `segmentFrames`.
        }
    }

    private func rebuildAccessibilityElements() {
        segmentAccessibilityElements = titles.indices.map { idx in
            SegmentAccessibilityElement(accessibilityContainer: self, segmentIndex: idx)
        }
        syncAccessibilityElements()
    }

    private func syncAccessibilityElements() {
        let count = titles.count
        guard segmentAccessibilityElements.count == count else { return }
        for idx in 0..<count {
            let elem = segmentAccessibilityElements[idx]
            elem.accessibilityLabel = titles[idx]
            var traits: UIAccessibilityTraits = [.button]
            if idx == _selectedIndex {
                traits.insert(.selected)
            }
            if !isEnabled {
                traits.insert(.notEnabled)
            }
            elem.accessibilityTraits = traits
            if segmentFrames.indices.contains(idx) {
                elem.accessibilityFrameInContainerSpace = segmentFrames[idx]
            } else if bounds.width > 0, bounds.height > 0, count > 0 {
                let segW = bounds.width / CGFloat(count)
                elem.accessibilityFrameInContainerSpace = CGRect(
                    x: segW * CGFloat(idx),
                    y: 0,
                    width: segW,
                    height: bounds.height
                )
            } else {
                elem.accessibilityFrameInContainerSpace = .zero
            }
        }
    }

    private func notifyAccessibilityLayoutIfNeeded() {
        if UIAccessibility.isVoiceOverRunning && window != nil {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    private func activateSegmentFromAccessibility(at index: Int) -> Bool {
        guard isEnabled, titles.indices.contains(index) else { return false }
        let changed = index != _selectedIndex
        if changed {
            _selectedIndex = index
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
            updateVisualState(animated: true)
            syncAccessibilityElements()
            sendActions(for: .valueChanged)
        } else {
            syncAccessibilityElements()
        }
        return true
    }

    // MARK: - Public UISegmentedControl-compatible API

    func configure(titles newTitles: [String], selectedIndex: Int = 0) {
        let clampedIndex = newTitles.isEmpty ? UISegmentedControl.noSegment : min(max(0, selectedIndex), newTitles.count - 1)
        if newTitles == titles {
            if _selectedIndex != clampedIndex {
                _selectedIndex = clampedIndex
                updateVisualState(animated: false)
                if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning {
                    syncAccessibilityElements()
                }
            }
            return
        }
        titles = newTitles
        rebuildLabels()
        _selectedIndex = clampedIndex
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        layoutIfNeeded()
        updateVisualState(animated: false)
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning {
            syncAccessibilityElements()
        }
        notifyAccessibilityLayoutIfNeeded()
    }

    func removeAllSegments() {
        titles = []
        rebuildLabels()
        _selectedIndex = UISegmentedControl.noSegment
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        syncAccessibilityElements()
        notifyAccessibilityLayoutIfNeeded()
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
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.25, bounce: 0.08) {
                self.layoutIfNeeded()
            }
        }
        syncAccessibilityElements()
        notifyAccessibilityLayoutIfNeeded()
    }

    func titleForSegment(at segment: Int) -> String? {
        titles.indices.contains(segment) ? titles[segment] : nil
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        guard !titles.isEmpty else {
            _selectedIndex = UISegmentedControl.noSegment
            updateVisualState(animated: false)
            syncAccessibilityElements()
            return
        }
        let clamped = index == UISegmentedControl.noSegment
            ? UISegmentedControl.noSegment
            : min(max(0, index), titles.count - 1)
        guard clamped != _selectedIndex else { return }
        isInteractiveSwipeActive = false
        _selectedIndex = clamped
        updateVisualState(animated: animated)
        syncAccessibilityElements()
    }

    /// Drives the resting glass pill continuously from the current segment toward the adjacent segment
    /// during horizontal sub-tab swipe (`progress` in `-1...1`, where `+1` is the next segment).
    func setInteractiveSwipeProgress(_ progress: CGFloat) {
        guard !isFingerDown, segmentFrames.indices.contains(_selectedIndex) else { return }
        isInteractiveSwipeActive = true
        restingThumbView.layer.removeAllAnimations()
        let clamped = min(max(progress, -1), 1)
        let delta = clamped > 0 ? 1 : (clamped < 0 ? -1 : 0)
        let targetIdx = _selectedIndex + delta
        guard delta != 0, segmentFrames.indices.contains(targetIdx) else {
            applyThumbGeometry(forIndex: _selectedIndex)
            return
        }
        let t = abs(clamped)
        let a = segmentFrames[_selectedIndex]
        let b = segmentFrames[targetIdx]
        let rect = CGRect(
            x: a.origin.x + (b.origin.x - a.origin.x) * t,
            y: a.origin.y + (b.origin.y - a.origin.y) * t,
            width: a.size.width + (b.size.width - a.size.width) * t,
            height: a.size.height + (b.size.height - a.size.height) * t
        )
        restingThumbView.isHidden = false
        restingThumbView.frame = rect
        let radius = rect.height / 2
        restingThumbView.layer.cornerRadius = radius
        let localBounds = CGRect(origin: .zero, size: rect.size)
        if localBounds != lastRestingThumbShadowBounds {
            lastRestingThumbShadowBounds = localBounds
            restingThumbView.layer.shadowPath = UIBezierPath(roundedRect: localBounds, cornerRadius: radius).cgPath
        }
    }

    /// Finishes an interactive horizontal sub-tab swipe by either committing to `commitToIndex`
    /// or springing cleanly back to the currently selected segment.
    func endInteractiveSwipe(commitToIndex: Int? = nil, animated: Bool = true) {
        isInteractiveSwipeActive = false
        if let idx = commitToIndex {
            setSelectedIndex(idx, animated: animated)
        } else {
            updateVisualState(animated: animated)
        }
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
        isAccessibilityElement = false
        shouldGroupAccessibilityChildren = true

        glassContainer.isUserInteractionEnabled = false
        glassContainer.clipsToBounds = false
        addSubview(glassContainer)

        trackGlassView.cornerConfiguration = .capsule()
        trackGlassView.isUserInteractionEnabled = false
        trackGlassView.clipsToBounds = false
        glassContainer.contentView.addSubview(trackGlassView)

        #if targetEnvironment(macCatalyst)
        macHoverPillView.layer.cornerCurve = .continuous
        macHoverPillView.isUserInteractionEnabled = false
        macHoverPillView.alpha = 0
        macHoverPillView.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        trackGlassView.contentView.addSubview(macHoverPillView)
        #endif

        restingThumbView.layer.cornerCurve = .continuous
        restingThumbView.isUserInteractionEnabled = false
        restingThumbView.layer.shadowColor = UIColor.black.cgColor
        restingThumbView.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        restingThumbView.layer.shadowRadius = 4
        trackGlassView.contentView.addSubview(restingThumbView)

        activeGlassLens.cornerConfiguration = .capsule()
        activeGlassLens.isUserInteractionEnabled = false
        activeGlassLens.alpha = 0
        activeGlassLens.isHidden = true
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
        cachedNaturalWidths = nil
        #if targetEnvironment(macCatalyst)
        macHoveredIndex = nil
        macHoverPillView.alpha = 0
        #endif
        titleLabels.forEach { $0.removeFromSuperview() }
        titleLabels = titles.map { text in
            let label = UILabel()
            label.text = text
            label.textAlignment = .center
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.isUserInteractionEnabled = false
            label.isAccessibilityElement = false
            trackGlassView.contentView.addSubview(label)
            return label
        }
        updateLabelStyles()
        rebuildAccessibilityElements()
    }

    private func naturalSegmentWidths() -> [CGFloat] {
        guard !titles.isEmpty else { return [] }
        if let cached = cachedNaturalWidths, cached.count == titles.count {
            return cached
        }
        let measured = titles.map { title -> CGFloat in
            let w = ceil((title as NSString).size(withAttributes: [.font: selectedTitleFont]).width)
            return max(44, w + horizontalItemPadding * 2)
        }
        let result: [CGFloat]
        if apportionsSegmentWidthsByContent {
            result = measured
        } else {
            let maxW = measured.max() ?? 56
            result = Array(repeating: maxW, count: titles.count)
        }
        cachedNaturalWidths = result
        return result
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
            syncAccessibilityElements()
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
        let boundsChanged = bounds.size != lastLayoutBoundsSize
        lastLayoutBoundsSize = bounds.size

        if !isFingerDown && !isInteractiveSwipeActive && (boundsChanged || restingThumbView.isHidden || restingThumbView.layer.animationKeys() == nil) {
            applyThumbGeometry(forIndex: _selectedIndex)
        }
        #if targetEnvironment(macCatalyst)
        if let hovered = macHoveredIndex, segmentFrames.indices.contains(hovered), hovered != _selectedIndex, !isFingerDown {
            let rect = segmentFrames[hovered]
            macHoverPillView.frame = rect
            macHoverPillView.layer.cornerRadius = rect.height * 0.5
        } else {
            macHoverPillView.alpha = 0
        }
        #endif
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning {
            syncAccessibilityElements()
        }
    }

    private func updateRestingThumbAppearance() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let trackEffect = UIGlassEffect(style: .regular)
        trackEffect.isInteractive = !subtleGlassStyle
        if subtleGlassStyle {
            trackEffect.tintColor = isDark
                ? UIColor.secondarySystemBackground.withAlphaComponent(0.32)
                : UIColor.systemBackground.withAlphaComponent(0.38)
        }
        trackGlassView.effect = trackEffect

        if isDark {
            restingThumbView.backgroundColor = UIColor.white.withAlphaComponent(subtleGlassStyle ? 0.14 : 0.20)
            restingThumbView.layer.shadowOpacity = subtleGlassStyle ? 0.10 : 0.24
            restingThumbView.layer.shadowRadius = subtleGlassStyle ? 2 : 4
        } else {
            restingThumbView.backgroundColor = UIColor.white.withAlphaComponent(subtleGlassStyle ? 0.72 : 0.88)
            restingThumbView.layer.shadowOpacity = subtleGlassStyle ? 0.04 : 0.10
            restingThumbView.layer.shadowRadius = subtleGlassStyle ? 2 : 4
        }
        activeGlassLens.layer.shadowOpacity = subtleGlassStyle ? 0.06 : 0.14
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
        let radius = target.height / 2
        restingThumbView.layer.cornerRadius = radius
        let localBounds = CGRect(origin: .zero, size: target.size)
        if localBounds != lastRestingThumbShadowBounds {
            lastRestingThumbShadowBounds = localBounds
            restingThumbView.layer.shadowPath = UIBezierPath(roundedRect: localBounds, cornerRadius: radius).cgPath
        }
    }

    private func updateActiveLensShadowPath(for bounds: CGRect) {
        guard bounds != lastActiveLensShadowBounds, bounds.width > 0, bounds.height > 0 else { return }
        lastActiveLensShadowBounds = bounds
        activeGlassLens.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    }

    private func updateVisualState(animated: Bool) {
        updateRestingThumbAppearance()
        let changes = {
            self.updateLabelStyles()
            self.applyThumbGeometry(forIndex: self._selectedIndex)
            self.restingThumbView.alpha = self.isFingerDown ? 0 : 1
            #if targetEnvironment(macCatalyst)
            if self.macHoveredIndex == self._selectedIndex || self.isFingerDown {
                self.macHoverPillView.alpha = 0
            }
            #endif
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

    /// Updates `activeGlassLens` strictly via `bounds` + `center` (never `frame`) so
    /// concurrent scale `transform` animations remain geometrically sound.
    private func updateLensGeometry(centerX: CGFloat, referenceIndex: Int) {
        guard segmentFrames.indices.contains(referenceIndex) else { return }
        let ref = segmentFrames[referenceIndex]
        let lensW = ref.width + 6
        let lensH = bounds.height + 4
        let minCenter = trackInset + ref.width / 2
        let maxCenter = bounds.width - trackInset - ref.width / 2
        let clampedX = min(max(centerX, minCenter), maxCenter)
        let targetBounds = CGRect(x: 0, y: 0, width: lensW, height: lensH)
        activeGlassLens.bounds = targetBounds
        updateActiveLensShadowPath(for: targetBounds)
        activeGlassLens.center = CGPoint(x: clampedX, y: bounds.midY)
    }

    private func shouldYieldLeftEdgeToSwipeBack() -> Bool {
        var responder: UIResponder? = next
        var depth = 0
        while let current = responder, depth < 24 {
            if let vc = current as? UIViewController {
                if let nav = vc.navigationController {
                    if nav.viewControllers.count > 1 {
                        return true
                    }
                    if nav.presentingViewController != nil,
                       nav.modalPresentationStyle == .fullScreen || nav.modalPresentationStyle == .overFullScreen {
                        return true
                    }
                }
                if vc.presentingViewController != nil,
                   vc.modalPresentationStyle == .fullScreen || vc.modalPresentationStyle == .overFullScreen {
                    return true
                }
                if vc is UITabBarController {
                    return false
                }
            }
            responder = current.next
            depth += 1
        }
        return false
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard !segmentFrames.isEmpty else { return false }
        // 用户决策：在支持左边缘右滑返回的页面中，物理左边缘（window.x < 22pt）让行给系统返回手势，
        // 避免在边缘容差带起手时闪烁玻璃镜头或误截返回手势。
        if let window = self.window,
           touch.location(in: window).x < 22,
           shouldYieldLeftEdgeToSwipeBack() {
            return false
        }
        feedback.prepare()
        let pt = touch.location(in: self)
        let idx = segmentIndex(forX: pt.x)
        guard idx != UISegmentedControl.noSegment else { return false }

        isFingerDown = true
        trackedIndex = idx
        #if targetEnvironment(macCatalyst)
        updateMacHoverIndex(nil)
        #endif

        updateLensGeometry(centerX: segmentFrames[idx].midX, referenceIndex: idx)
        activeGlassLens.isHidden = false
        if UIAccessibility.isReduceMotionEnabled {
            activeGlassLens.transform = .identity
            activeGlassLens.alpha = 1
            restingThumbView.alpha = 0
            updateLabelStyles()
        } else {
            activeGlassLens.transform = CGAffineTransform(scaleX: 0.94, y: 0.92)
            UIView.animate(
                springDuration: 0.24,
                bounce: 0.18,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.activeGlassLens.alpha = 1
                self.activeGlassLens.transform = .identity
                self.restingThumbView.alpha = 0
                self.updateLabelStyles()
            }
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isFingerDown, !segmentFrames.isEmpty else { return false }
        let pt = touch.location(in: self)
        let idx = segmentIndex(forX: pt.x)
        let segmentChanged = (idx != UISegmentedControl.noSegment && idx != trackedIndex)
        if segmentChanged {
            trackedIndex = idx
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
            updateLabelStyles()
        }
        let refIdx = trackedIndex != UISegmentedControl.noSegment ? trackedIndex : max(0, _selectedIndex)
        guard segmentFrames.indices.contains(refIdx) else { return true }

        let ref = segmentFrames[refIdx]
        let lensW = ref.width + 6
        let lensH = bounds.height + 4
        let minCenter = trackInset + ref.width / 2
        let maxCenter = bounds.width - trackInset - ref.width / 2
        let clampedX = min(max(pt.x, minCenter), maxCenter)

        let targetLensBounds = CGRect(x: 0, y: 0, width: lensW, height: lensH)
        if UIAccessibility.isReduceMotionEnabled {
            activeGlassLens.bounds = targetLensBounds
            updateActiveLensShadowPath(for: targetLensBounds)
            activeGlassLens.center = CGPoint(x: clampedX, y: bounds.midY)
        } else if segmentChanged {
            // Track horizontal center immediately at 120Hz; only spring-animate width
            // changes when crossing into a differently sized segment.
            activeGlassLens.center = CGPoint(x: clampedX, y: bounds.midY)
            updateActiveLensShadowPath(for: targetLensBounds)
            UIView.animate(
                springDuration: 0.18,
                bounce: 0.08,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.activeGlassLens.bounds = targetLensBounds
            }
        } else {
            activeGlassLens.center = CGPoint(x: clampedX, y: bounds.midY)
        }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        #if targetEnvironment(macCatalyst)
        if let touch, !bounds.insetBy(dx: -16, dy: -20).contains(touch.location(in: self)) {
            finishTracking(commit: false)
            return
        }
        #endif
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

        let applySettledState = {
            if self.segmentFrames.indices.contains(targetIndex) {
                self.updateLensGeometry(centerX: self.segmentFrames[targetIndex].midX, referenceIndex: targetIndex)
            }
            self.activeGlassLens.transform = .identity
            self.activeGlassLens.alpha = 0
            self.restingThumbView.alpha = 1
            self.applyThumbGeometry(forIndex: self._selectedIndex)
            self.updateLabelStyles()
        }

        if UIAccessibility.isReduceMotionEnabled {
            applySettledState()
            activeGlassLens.isHidden = true
        } else {
            UIView.animate(
                springDuration: 0.30,
                bounce: 0.16,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: applySettledState,
                completion: { [weak self] _ in
                    guard let self, !self.isFingerDown else { return }
                    self.activeGlassLens.isHidden = true
                }
            )
        }
        syncAccessibilityElements()

        if changed {
            sendActions(for: .valueChanged)
        }
    }
}

#if targetEnvironment(macCatalyst)
private extension LiquidGlassSegmentedControl {
    @objc func handleMacHover(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            guard isEnabled, !isFingerDown, !isInteractiveSwipeActive else {
                updateMacHoverIndex(nil)
                return
            }
            let pt = recognizer.location(in: self)
            if let idx = segmentFrames.firstIndex(where: { $0.contains(pt) }), idx != _selectedIndex {
                updateMacHoverIndex(idx)
            } else {
                updateMacHoverIndex(nil)
            }
        default:
            updateMacHoverIndex(nil)
        }
    }

    func updateMacHoverIndex(_ newIndex: Int?) {
        guard newIndex != macHoveredIndex else { return }
        macHoveredIndex = newIndex
        let apply = {
            if let idx = newIndex,
               self.segmentFrames.indices.contains(idx),
               idx != self._selectedIndex,
               !self.isFingerDown {
                let rect = self.segmentFrames[idx]
                self.macHoverPillView.frame = rect
                self.macHoverPillView.layer.cornerRadius = rect.height * 0.5
                self.macHoverPillView.alpha = 1
            } else {
                self.macHoverPillView.alpha = 0
            }
        }
        if UIAccessibility.isReduceMotionEnabled {
            apply()
        } else {
            UIView.animate(
                withDuration: 0.14,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply
            )
        }
    }
}

extension LiquidGlassSegmentedControl: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        for (idx, frame) in segmentFrames.enumerated() where frame.contains(request.location) {
            return UIPointerRegion(rect: frame, identifier: idx as NSNumber)
        }
        return nil
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        guard let idx = (region.identifier as? NSNumber)?.intValue,
              segmentFrames.indices.contains(idx) else {
            return nil
        }
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        let targetView: UIView
        let shapeRect: CGRect
        if titleLabels.indices.contains(idx), titleLabels[idx].window != nil {
            targetView = titleLabels[idx]
            shapeRect = convert(segmentFrames[idx], to: targetView.superview ?? self)
        } else {
            guard window != nil else { return nil }
            targetView = self
            shapeRect = segmentFrames[idx]
        }
        let preview = UITargetedPreview(view: targetView, parameters: params)
        let shape = UIPointerShape.roundedRect(shapeRect, radius: shapeRect.height * 0.5)
        return UIPointerStyle(effect: .hover(preview), shape: shape)
    }
}
#endif

// MARK: - Single-Layer Liquid Glass Segmented Bar for SwiftUI
// 铁律：全项目所有悬浮分页器与切换器统一使用单层真液态玻璃
// `LiquidGlassSegmentedControl`，严禁退回裸 `Picker(.segmented)` 或双层套壳。
// 用户决策：小说收藏公开/私密切换保持单层液态玻璃胶囊。

struct LiquidGlassSegmentedBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int
    var height: CGFloat = PixAPLayoutTokens.segmentHeightStandalone
    var apportionsByContent: Bool = true
    var horizontalItemPadding: CGFloat = 14
    var fillsProposedWidth: Bool = false
    var fontSize: CGFloat = 14
    var interactiveSwipeProgress: CGFloat? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl()
        control.preferredControlHeight = height
        control.apportionsSegmentWidthsByContent = apportionsByContent
        control.horizontalItemPadding = horizontalItemPadding
        control.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
        control.selectedTitleFont = .systemFont(ofSize: fontSize, weight: .semibold)
        control.addTarget(
            context.coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        syncSegments(on: control)
        return control
    }

    func updateUIView(_ uiView: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if uiView.preferredControlHeight != height { uiView.preferredControlHeight = height }
        if uiView.apportionsSegmentWidthsByContent != apportionsByContent { uiView.apportionsSegmentWidthsByContent = apportionsByContent }
        if uiView.horizontalItemPadding != horizontalItemPadding { uiView.horizontalItemPadding = horizontalItemPadding }
        if abs(uiView.titleFont.pointSize - fontSize) > 0.1 {
            uiView.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
            uiView.selectedTitleFont = .systemFont(ofSize: fontSize, weight: .semibold)
        }
        let rebuilt = syncSegments(on: uiView)
        if let progress = interactiveSwipeProgress {
            context.coordinator.wasSwiping = true; uiView.setInteractiveSwipeProgress(progress)
        } else if context.coordinator.wasSwiping {
            context.coordinator.wasSwiping = false
            if !rebuilt { uiView.endInteractiveSwipe(commitToIndex: nil, animated: true) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LiquidGlassSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            if fillsProposedWidth {
                width = max(proposedWidth, 120)
            } else {
                width = min(max(intrinsic.width, 120), proposedWidth)
            }
        } else {
            width = max(intrinsic.width, 120)
        }
        return CGSize(width: width, height: height)
    }

    @discardableResult
    private func syncSegments(on control: LiquidGlassSegmentedControl) -> Bool {
        var needsRebuild = control.numberOfSegments != titles.count
        if !needsRebuild {
            for (idx, title) in titles.enumerated() where control.titleForSegment(at: idx) != title {
                needsRebuild = true
                break
            }
        }
        if needsRebuild {
            control.removeAllSegments()
            for (idx, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: idx, animated: false)
            }
        }
        let clamped: Int
        if titles.isEmpty || selectedIndex == UISegmentedControl.noSegment {
            clamped = UISegmentedControl.noSegment
        } else {
            clamped = min(max(0, selectedIndex), titles.count - 1)
        }
        if control.selectedSegmentIndex != clamped {
            control.setSelectedIndex(clamped, animated: !needsRebuild && control.window != nil)
        }
        return needsRebuild
    }

    final class Coordinator: NSObject {
        var parent: LiquidGlassSegmentedBar
        var wasSwiping = false
        init(_ parent: LiquidGlassSegmentedBar) {
            self.parent = parent
        }

        @objc func valueChanged(_ sender: LiquidGlassSegmentedControl) {
            let idx = sender.selectedSegmentIndex
            guard idx >= 0, idx != parent.selectedIndex else { return }
            PixAPHaptics.selection()
            parent.selectedIndex = idx
        }
    }
}
