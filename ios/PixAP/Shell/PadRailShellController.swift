import ImageIO
import PixAPCore
import UIKit

/// Pure UIKit iOS 26/27 Liquid Glass floating navigation rail for iPad (#15).
///
/// Built directly on UIKit's `UIGlassContainerEffect` + `UIGlassEffect(style: .regular, isInteractive: true)`
/// and a live `UIGlassEffect(style: .clear, isInteractive: true)` floating lens
/// bubble so touches are NEVER swallowed by a SwiftUI hosting gesture and your
/// finger gets genuine Liquid Glass inflation, refraction, elastic stretch, and
/// continuous tracking across tabs — identical to iPhone's `UITabBar`.
private final class NativeLiquidGlassRailView: UIView {
    private final class RailItemAccessibilityElement: UIAccessibilityElement {
        let tabIndex: Int
        weak var rail: NativeLiquidGlassRailView?

        init(accessibilityContainer container: NativeLiquidGlassRailView, tabIndex: Int) {
            self.tabIndex = tabIndex
            self.rail = container
            super.init(accessibilityContainer: container)
        }

        override func accessibilityActivate() -> Bool {
            guard let rail else { return false }
            return rail.activateTabFromAccessibility(at: tabIndex)
        }
    }

    // 用户决策：3.0 悬浮侧边栏与 iPhone 底部 4+1 主导航保持一致（首页 / 榜单 / 动态 / 搜索 / 我的）。
    private let symbols = ["house", "chart.bar", "safari", "magnifyingglass", "person.crop.circle"]
    private let filledSymbols = ["house.fill", "chart.bar.fill", "safari.fill", "magnifyingglass", "person.crop.circle.fill"]

    private static let railWidth: CGFloat = 58
    private static let itemHeight: CGFloat = 50
    private static let trackPadding: CGFloat = 5
    private static let avatarGap: CGFloat = 10
    private static let avatarSize: CGFloat = 50

    private let glassContainer: UIVisualEffectView
    private let trackGlassView: UIVisualEffectView
    #if targetEnvironment(macCatalyst)
    private let macHoverPillView = UIView()
    private var macHoveredIndex: Int?
    #endif
    private let restingPillView = UIView()
    private let activeGlassLens: UIVisualEffectView
    private var iconViews: [UIImageView] = []
    private var tabAccessibilityElements: [RailItemAccessibilityElement] = []

    private let avatarGlassView: UIVisualEffectView
    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()

    private let feedback = UISelectionFeedbackGenerator()
    private var selectedIndex: Int = 0
    private var trackedIndex: Int = 0
    private var titles: [String] = Array(repeating: "", count: 5)
    private var hasAccount = false
    private var isFingerDown = false
    private var didGlideToAnotherTab = false
    private var continuousBubbleCenterY: CGFloat?
    private var lastTouchY: CGFloat = 0

    private var displayedIndex: Int {
        isFingerDown ? trackedIndex : selectedIndex
    }

    var onSelectTab: ((Int) -> Void)?
    var onTapProfile: (() -> Void)?

    override init(frame: CGRect) {
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 12
        self.glassContainer = UIVisualEffectView(effect: containerEffect)

        let trackEffect = UIGlassEffect(style: .regular)
        trackEffect.isInteractive = true
        self.trackGlassView = UIVisualEffectView(effect: trackEffect)

        let lensEffect = UIGlassEffect(style: .clear)
        lensEffect.isInteractive = true
        self.activeGlassLens = UIVisualEffectView(effect: lensEffect)

        let avatarEffect = UIGlassEffect(style: .regular)
        avatarEffect.isInteractive = true
        self.avatarGlassView = UIVisualEffectView(effect: avatarEffect)

        super.init(frame: frame)
        buildHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let trackH = CGFloat(symbols.count) * Self.itemHeight + Self.trackPadding * 2
        let totalH = hasAccount ? (trackH + Self.avatarGap + Self.avatarSize) : trackH
        return CGSize(width: Self.railWidth, height: totalH)
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateVisualState(animated: false)
    }

    // MARK: - Accessibility (VoiceOver)

    override var accessibilityElements: [Any]? {
        get {
            if tabAccessibilityElements.count != symbols.count {
                tabAccessibilityElements = symbols.indices.map {
                    RailItemAccessibilityElement(accessibilityContainer: self, tabIndex: $0)
                }
            }
            syncAccessibilityElements()
            var elements: [Any] = tabAccessibilityElements
            if hasAccount && !avatarGlassView.isHidden {
                elements.append(avatarButton)
            }
            return elements
        }
        set {
            // Dynamically managed from `titles`, `selectedIndex`, and `hasAccount`.
        }
    }

    private func syncAccessibilityElements() {
        guard tabAccessibilityElements.count == symbols.count else { return }
        let fallbackLabels = PixAPL10n.tabLabels(language: PixAPRuntime.shared.settings.language)
        for idx in symbols.indices {
            let elem = tabAccessibilityElements[idx]
            let title = titles.indices.contains(idx) && !titles[idx].isEmpty
                ? titles[idx]
                : (fallbackLabels.indices.contains(idx) ? fallbackLabels[idx] : "")
            elem.accessibilityLabel = title
            var traits: UIAccessibilityTraits = [.button]
            if idx == selectedIndex {
                traits.insert(.selected)
            }
            elem.accessibilityTraits = traits
            elem.accessibilityFrameInContainerSpace = trackGlassView.convert(itemRect(at: idx), to: self)
        }
    }

    private func notifyAccessibilityLayoutIfNeeded() {
        if UIAccessibility.isVoiceOverRunning && window != nil {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    private func activateTabFromAccessibility(at index: Int) -> Bool {
        guard symbols.indices.contains(index) else { return false }
        let changed = index != selectedIndex
        if changed {
            selectedIndex = index
            trackedIndex = index
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
            updateVisualState(animated: true)
        }
        syncAccessibilityElements()
        onSelectTab?(index)
        return true
    }

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false
        isAccessibilityElement = false
        shouldGroupAccessibilityChildren = true

        glassContainer.frame = bounds
        glassContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glassContainer.clipsToBounds = false
        addSubview(glassContainer)

        trackGlassView.cornerConfiguration = .capsule()
        trackGlassView.clipsToBounds = false
        glassContainer.contentView.addSubview(trackGlassView)

        #if targetEnvironment(macCatalyst)
        macHoverPillView.layer.cornerCurve = .continuous
        macHoverPillView.isUserInteractionEnabled = false
        macHoverPillView.alpha = 0
        macHoverPillView.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        trackGlassView.contentView.addSubview(macHoverPillView)
        #endif

        // Subtle resting selection indicator inside the track when idle.
        restingPillView.layer.cornerCurve = .continuous
        restingPillView.isUserInteractionEnabled = false
        trackGlassView.contentView.addSubview(restingPillView)

        for _ in symbols.indices {
            let iv = UIImageView()
            iv.contentMode = .center
            iv.isUserInteractionEnabled = false
            iv.isAccessibilityElement = false
            iconViews.append(iv)
            trackGlassView.contentView.addSubview(iv)
        }
        tabAccessibilityElements = symbols.indices.map {
            RailItemAccessibilityElement(accessibilityContainer: self, tabIndex: $0)
        }

        // Genuine floating Liquid Glass refracting bubble lens that inflates and
        // glides continuously with the user's finger!
        activeGlassLens.cornerConfiguration = .capsule()
        activeGlassLens.isUserInteractionEnabled = false
        activeGlassLens.alpha = 0
        activeGlassLens.layer.shadowColor = UIColor.black.cgColor
        activeGlassLens.layer.shadowOpacity = 0.14
        activeGlassLens.layer.shadowRadius = 12
        activeGlassLens.layer.shadowOffset = CGSize(width: 0, height: 4)
        glassContainer.contentView.addSubview(activeGlassLens)

        avatarGlassView.cornerConfiguration = .capsule()
        avatarGlassView.isHidden = true
        glassContainer.contentView.addSubview(avatarGlassView)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.tintColor = .secondaryLabel
        avatarImageView.image = UIImage(systemName: "person.crop.circle")
        avatarImageView.isUserInteractionEnabled = false
        avatarImageView.isAccessibilityElement = false
        avatarGlassView.contentView.addSubview(avatarImageView)

        avatarButton.backgroundColor = .clear
        avatarButton.isPointerInteractionEnabled = true
        avatarButton.addTarget(self, action: #selector(handleProfileTap), for: .touchUpInside)
        avatarGlassView.contentView.addSubview(avatarButton)

        addInteraction(UIPointerInteraction(delegate: self))
        #if targetEnvironment(macCatalyst)
        let toolTipInteraction = UIToolTipInteraction()
        toolTipInteraction.delegate = self
        addInteraction(toolTipInteraction)
        let hoverGesture = UIHoverGestureRecognizer(target: self, action: #selector(handleMacHover(_:)))
        trackGlassView.addGestureRecognizer(hoverGesture)
        #endif
        updateVisualState(animated: false)
        syncAccessibilityElements()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width > 0 ? bounds.width : Self.railWidth
        let trackH = CGFloat(symbols.count) * Self.itemHeight + Self.trackPadding * 2
        trackGlassView.frame = CGRect(x: 0, y: 0, width: w, height: trackH)

        for (i, iv) in iconViews.enumerated() {
            let rect = itemRect(at: i)
            iv.bounds = CGRect(origin: .zero, size: rect.size)
            iv.center = CGPoint(x: rect.midX, y: rect.midY)
        }

        layoutSelectionIndicators(velocityY: 0)

        let avatarY = trackH + Self.avatarGap
        avatarGlassView.frame = CGRect(
            x: (w - Self.avatarSize) / 2,
            y: avatarY,
            width: Self.avatarSize,
            height: Self.avatarSize
        )
        avatarButton.frame = avatarGlassView.bounds
        let inset: CGFloat = 5
        avatarImageView.frame = avatarGlassView.bounds.insetBy(dx: inset, dy: inset)
        avatarImageView.layer.cornerRadius = (Self.avatarSize - inset * 2) / 2
        syncAccessibilityElements()
    }

    private func itemRect(at index: Int) -> CGRect {
        let w = trackGlassView.bounds.width > 0 ? trackGlassView.bounds.width : Self.railWidth
        let itemY = Self.trackPadding + CGFloat(index) * Self.itemHeight
        return CGRect(x: 0, y: itemY, width: w, height: Self.itemHeight)
    }

    private func centerYForIndex(_ index: Int) -> CGFloat {
        Self.trackPadding + (CGFloat(index) + 0.5) * Self.itemHeight
    }

    private func layoutSelectionIndicators(velocityY: CGFloat) {
        let w = bounds.width > 0 ? bounds.width : Self.railWidth
        let pillW = w - 8
        let pillH = Self.itemHeight - 6
        let targetCenterY = continuousBubbleCenterY ?? centerYForIndex(selectedIndex)

        restingPillView.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
        restingPillView.center = CGPoint(x: w / 2, y: centerYForIndex(selectedIndex))
        restingPillView.layer.cornerRadius = min(pillW, pillH) / 2

        #if targetEnvironment(macCatalyst)
        if let hovered = macHoveredIndex, !isFingerDown, hovered != selectedIndex {
            macHoverPillView.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
            macHoverPillView.center = CGPoint(x: w / 2, y: centerYForIndex(hovered))
            macHoverPillView.layer.cornerRadius = min(pillW, pillH) / 2
            macHoverPillView.alpha = 1
        } else {
            macHoverPillView.alpha = 0
        }
        #endif

        let lensW = w + 10
        let lensH = Self.itemHeight + 6
        activeGlassLens.bounds = CGRect(x: 0, y: 0, width: lensW, height: lensH)
        activeGlassLens.center = CGPoint(x: w / 2, y: targetCenterY)
        if isFingerDown {
            let stretch = min(0.16, abs(velocityY) * 0.008)
            activeGlassLens.transform = CGAffineTransform(
                scaleX: 1.08 - stretch * 0.35,
                y: 1.12 + stretch
            )
        } else {
            activeGlassLens.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
    }

    func setSelection(_ index: Int, animated: Bool) {
        let clamped = min(max(0, index), symbols.count - 1)
        guard clamped != selectedIndex else { return }
        selectedIndex = clamped
        if !isFingerDown {
            trackedIndex = clamped
        }
        #if targetEnvironment(macCatalyst)
        if macHoveredIndex == clamped {
            updateMacHoverIndex(nil)
        }
        #endif
        updateVisualState(animated: animated)
        syncAccessibilityElements()
    }

    func configureAccount(name: String?, avatar: UIImage?, labels: [String]?) {
        var accessibilityChanged = false
        if let labels, labels.count == symbols.count, titles != labels {
            titles = labels
            accessibilityChanged = true
        }
        let showAccount = (name != nil && !(name?.isEmpty ?? true))
        if showAccount != hasAccount {
            hasAccount = showAccount
            avatarGlassView.isHidden = !showAccount
            invalidateIntrinsicContentSize()
            setNeedsLayout()
            accessibilityChanged = true
        }
        avatarButton.accessibilityLabel = name
        if let avatar {
            avatarImageView.image = avatar
            avatarImageView.contentMode = .scaleAspectFill
        } else {
            avatarImageView.image = UIImage(systemName: "person.crop.circle")
            avatarImageView.contentMode = .scaleAspectFit
        }
        syncAccessibilityElements()
        if accessibilityChanged {
            notifyAccessibilityLayoutIfNeeded()
        }
    }

    private func updateVisualState(animated: Bool) {
        let accent = tintColor ?? .systemBlue
        if let lensEffect = activeGlassLens.effect as? UIGlassEffect {
            lensEffect.tintColor = accent.withAlphaComponent(0.18)
        }

        let activeIdx = displayedIndex
        let applyBlock = {
            self.restingPillView.backgroundColor = accent.withAlphaComponent(self.isFingerDown ? 0.06 : 0.16)
            self.activeGlassLens.alpha = self.isFingerDown ? 1.0 : 0.0

            for (i, iv) in self.iconViews.enumerated() {
                let isSelected = (i == activeIdx)
                let symbolName = isSelected ? self.filledSymbols[i] : self.symbols[i]
                let weight: UIImage.SymbolWeight = isSelected ? .semibold : .regular
                let ptSize: CGFloat = (isSelected && self.isFingerDown) ? 20 : 18
                iv.image = UIImage(
                    systemName: symbolName,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: ptSize, weight: weight)
                )
                iv.tintColor = isSelected ? accent : .label
                iv.transform = (isSelected && self.isFingerDown)
                    ? CGAffineTransform(scaleX: 1.15, y: 1.15)
                    : .identity
            }
            self.layoutSelectionIndicators(velocityY: 0)
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                springDuration: 0.30,
                bounce: 0.26,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: applyBlock
            )
        } else {
            applyBlock()
        }
    }

    // MARK: - Direct Touch & Continuous Glide Handling

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha >= 0.01 else { return nil }
        if !avatarGlassView.isHidden {
            let avatarPt = convert(point, to: avatarGlassView)
            if avatarGlassView.bounds.insetBy(dx: -4, dy: -4).contains(avatarPt) {
                return avatarButton
            }
        }
        if trackGlassView.frame.insetBy(dx: -6, dy: -4).contains(point) {
            return self
        }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        #if targetEnvironment(macCatalyst)
        updateMacHoverIndex(nil)
        #endif
        let loc = touch.location(in: trackGlassView)
        lastTouchY = loc.y
        isFingerDown = true
        trackedIndex = selectedIndex
        didGlideToAnotherTab = false
        feedback.prepare()
        updateTouchLocation(loc, velocityY: 0, animated: true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let loc = touch.location(in: trackGlassView)
        let dy = loc.y - lastTouchY
        lastTouchY = loc.y
        updateTouchLocation(loc, velocityY: dy, animated: false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if targetEnvironment(macCatalyst)
        if let touch = touches.first {
            let loc = touch.location(in: trackGlassView)
            if !trackGlassView.bounds.insetBy(dx: -16, dy: -16).contains(loc) {
                finishTouchInteraction()
                return
            }
        }
        #endif
        let finalIndex: Int
        if let touch = touches.first {
            let loc = touch.location(in: trackGlassView)
            finalIndex = indexForY(loc.y)
        } else {
            finalIndex = trackedIndex
        }
        let shouldSwitch = finalIndex != selectedIndex
        let shouldReselect = !shouldSwitch && !didGlideToAnotherTab
        if shouldSwitch {
            if PixAPHaptics.isEnabled && finalIndex != trackedIndex {
                feedback.selectionChanged()
            }
            selectedIndex = finalIndex
        }
        finishTouchInteraction()
        if shouldSwitch || shouldReselect {
            onSelectTab?(selectedIndex)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouchInteraction()
    }

    private func indexForY(_ y: CGFloat) -> Int {
        let raw = Int(floor((y - Self.trackPadding) / Self.itemHeight))
        return min(max(0, raw), symbols.count - 1)
    }

    private func updateTouchLocation(_ loc: CGPoint, velocityY: CGFloat, animated: Bool) {
        let minY = centerYForIndex(0)
        let maxY = centerYForIndex(symbols.count - 1)
        let clampedY = min(max(loc.y, minY - 6), maxY + 6)
        continuousBubbleCenterY = clampedY

        let hovered = indexForY(loc.y)
        let hoveredChanged = hovered != trackedIndex
        if hoveredChanged {
            trackedIndex = hovered
            if hovered != selectedIndex {
                didGlideToAnotherTab = true
            }
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
        }

        // Only move the refracting lens and highlight during drag; defer committing
        // `onSelectTab` until `touchesEnded` so gliding across tabs never mounts or
        // fetches intermediate tab controllers.
        if animated || hoveredChanged {
            updateVisualState(animated: true)
        } else {
            layoutSelectionIndicators(velocityY: velocityY)
        }
    }

    private func finishTouchInteraction() {
        isFingerDown = false
        didGlideToAnotherTab = false
        trackedIndex = selectedIndex
        continuousBubbleCenterY = nil
        updateVisualState(animated: true)
        syncAccessibilityElements()
    }

    @objc private func handleProfileTap() {
        PixAPHaptics.impact(.light)
        onTapProfile?()
    }

    #if targetEnvironment(macCatalyst)
    @objc private func handleMacHover(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            guard !isFingerDown else {
                updateMacHoverIndex(nil)
                return
            }
            let pt = recognizer.location(in: trackGlassView)
            guard trackGlassView.bounds.contains(pt) else {
                updateMacHoverIndex(nil)
                return
            }
            let rawIndex = Int(floor((pt.y - Self.trackPadding) / Self.itemHeight))
            if symbols.indices.contains(rawIndex), rawIndex != selectedIndex {
                updateMacHoverIndex(rawIndex)
            } else {
                updateMacHoverIndex(nil)
            }
        default:
            updateMacHoverIndex(nil)
        }
    }

    private func updateMacHoverIndex(_ newIndex: Int?) {
        guard newIndex != macHoveredIndex else { return }
        macHoveredIndex = newIndex
        let apply = {
            if let idx = newIndex, !self.isFingerDown, idx != self.selectedIndex {
                let w = self.bounds.width > 0 ? self.bounds.width : Self.railWidth
                let pillW = w - 8
                let pillH = Self.itemHeight - 6
                self.macHoverPillView.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
                self.macHoverPillView.center = CGPoint(x: w / 2, y: self.centerYForIndex(idx))
                self.macHoverPillView.layer.cornerRadius = min(pillW, pillH) / 2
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
    #endif
}

#if targetEnvironment(macCatalyst)
extension NativeLiquidGlassRailView: UIToolTipInteractionDelegate {
    func toolTipInteraction(
        _ interaction: UIToolTipInteraction,
        configurationAt point: CGPoint
    ) -> UIToolTipConfiguration? {
        if hasAccount && !avatarGlassView.isHidden {
            let avatarPt = convert(point, to: avatarGlassView)
            if avatarGlassView.bounds.contains(avatarPt),
               let name = avatarButton.accessibilityLabel, !name.isEmpty {
                return UIToolTipConfiguration(toolTip: name, in: avatarGlassView.frame)
            }
        }
        let trackPt = convert(point, to: trackGlassView)
        guard trackGlassView.bounds.contains(trackPt) else { return nil }
        let idx = Int(floor((trackPt.y - Self.trackPadding) / Self.itemHeight))
        guard symbols.indices.contains(idx) else { return nil }
        let fallbackLabels = PixAPL10n.tabLabels(language: PixAPRuntime.shared.settings.language)
        let title = (titles.indices.contains(idx) && !titles[idx].isEmpty)
            ? titles[idx]
            : (fallbackLabels.indices.contains(idx) ? fallbackLabels[idx] : "")
        guard !title.isEmpty else { return nil }
        let rect = trackGlassView.convert(itemRect(at: idx), to: self)
        return UIToolTipConfiguration(toolTip: "\(title) (⌘\(idx + 1))", in: rect)
    }
}
#endif

extension NativeLiquidGlassRailView: UIPointerInteractionDelegate {
    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        regionFor request: UIPointerRegionRequest,
        defaultRegion: UIPointerRegion
    ) -> UIPointerRegion? {
        let trackPoint = convert(request.location, to: trackGlassView)
        guard trackGlassView.bounds.contains(trackPoint) else { return nil }
        let rawIndex = Int(floor((trackPoint.y - Self.trackPadding) / Self.itemHeight))
        guard iconViews.indices.contains(rawIndex) else { return nil }
        let rect = trackGlassView.convert(itemRect(at: rawIndex), to: self)
        return UIPointerRegion(rect: rect, identifier: NSNumber(value: rawIndex))
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard let idx = (region.identifier as? NSNumber)?.intValue,
              iconViews.indices.contains(idx),
              iconViews[idx].window != nil else {
            return nil
        }
        let iconView = iconViews[idx]
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        let target = UITargetedPreview(view: iconView, parameters: params)
        let baseRect = trackGlassView.convert(itemRect(at: idx), to: iconView.superview ?? trackGlassView)
        let shapeRect = baseRect.insetBy(dx: 4, dy: 3)
        let shape = UIPointerShape.roundedRect(shapeRect, radius: min(shapeRect.width, shapeRect.height) / 2)
        return UIPointerStyle(effect: .highlight(target), shape: shape)
    }
}

final class PadRailShellController: PhoneTabShellController {
    private struct AvatarFileSignature: Equatable, Sendable {
        let path: String
        let modificationDate: Date?
        let fileSize: Int?
    }

    private var railView: NativeLiquidGlassRailView?
    private var avatarPath: String?
    private var avatarSignature: AvatarFileSignature?
    private var cachedAvatarImage: UIImage?
    private var avatarLoadGeneration = 0
    private var avatarLoadTask: Task<Void, Never>?
    private var latestAccountName: String?
    private var latestTabLabels: [String] = []
    private var railShown = false
    private var lastUsesFloatingRail = false
    private var appliedSizeClassOverride: UIUserInterfaceSizeClass?
    private static let railWidth: CGFloat = 58
    private static let railMargin: CGFloat = 11

    // 用户决策：iPad / Mac 宽屏（≥ 600pt）及 iPhone Duo 展开内屏（短边 ≥ 550pt、宽 ≥ 600pt）统一启用左侧悬浮液态玻璃 Rail。
    override var usesFloatingRail: Bool {
        guard isViewLoaded else { return false }
        let size = view.bounds.size
        return size.width >= 600 && UIDevice.current.isPadOrMac(for: size)
    }

    private func ensureRailViewInstalled() -> NativeLiquidGlassRailView {
        if let existing = railView {
            return existing
        }
        let rail = NativeLiquidGlassRailView()
        rail.alpha = 0
        rail.transform = CGAffineTransform(translationX: -75, y: 0)
        rail.isUserInteractionEnabled = false
        rail.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rail)
        NSLayoutConstraint.activate([
            rail.leftAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leftAnchor, constant: Self.railMargin),
            rail.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            rail.widthAnchor.constraint(equalToConstant: Self.railWidth),
        ])
        rail.onSelectTab = { [weak self] index in
            self?.select(index)
        }
        rail.onTapProfile = { [weak self] in
            Task { [weak self] in
                let account = await PixAPRuntime.shared.auth.activeAccount()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let uidStr = account?.userId, let uid = Int(uidStr), uid > 0 {
                        PixAPNavigationBus.navigate(
                            .userProfile(id: uid, name: account?.name ?? "")
                        )
                    } else {
                        self.presentNativeLogin()
                    }
                }
            }
        }
        let initialIndex = destinationIndex(for: selectedTab)
            ?? min(max(0, PixAPRuntime.shared.settings.welcomeTabIndex), 4)
        rail.setSelection(initialIndex, animated: false)
        rail.configureAccount(name: latestAccountName, avatar: cachedAvatarImage, labels: latestTabLabels)
        railView = rail
        if let path = avatarPath, !path.isEmpty, cachedAvatarImage == nil {
            updateAccount(name: latestAccountName, avatarPath: path, labels: latestTabLabels)
        }
        return rail
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        railShown = false
        lastUsesFloatingRail = usesFloatingRail
        if lastUsesFloatingRail {
            _ = ensureRailViewInstalled()
        }
        refreshNavigation(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        // 用户决策：iPad / Mac / 折叠屏内屏壳层复用基类 `PhoneTabShellController.viewDidAppear` 的按频率启动更新检查逻辑。
        super.viewDidAppear(animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let floating = usesFloatingRail
        let desiredOverride: UIUserInterfaceSizeClass = {
            if floating {
                // 折叠屏展开内屏（idiom == .phone）显式覆写 .regular，确保内屏竖屏（669×951）下
                // SwiftUI NavigationSplitView 与所有系统控件完整按 iPad 双栏行为工作。
                return UIDevice.current.isNativePadOrMac ? .unspecified : .regular
            }
            return UIDevice.current.isNativePadOrMac ? .compact : .unspecified
        }()
        if appliedSizeClassOverride != desiredOverride {
            appliedSizeClassOverride = desiredOverride
            traitOverrides.horizontalSizeClass = desiredOverride
        }
        if floating != lastUsesFloatingRail {
            lastUsesFloatingRail = floating
            if !UIDevice.current.isNativePadOrMac {
                setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
        refreshNavigation(animated: view.window != nil)
        if let railView {
            view.bringSubviewToFront(railView)
        }
    }

    override func select(_ index: Int) {
        super.select(index)
        railView?.setSelection(index, animated: view.window != nil)
    }

    override func tabBarController(
        _ tabBarController: UITabBarController,
        didSelectTab selectedTab: UITab,
        previousTab: UITab?
    ) {
        super.tabBarController(tabBarController, didSelectTab: selectedTab, previousTab: previousTab)
        if let index = destinationIndex(for: selectedTab) {
            railView?.setSelection(index, animated: false)
        }
    }

    override func refreshNavigation(animated: Bool) {
        super.refreshNavigation(animated: animated)
        let floating = usesFloatingRail
        let visible = floating && chromeVisible
        let activeRail: NativeLiquidGlassRailView? = visible ? ensureRailViewInstalled() : railView
        if visible, let index = destinationIndex(for: selectedTab) {
            activeRail?.setSelection(index, animated: false)
        }
        let steadyInset = floating ? view.safeAreaInsets.left + Self.railWidth + 2 * Self.railMargin : 0
        reserveRailSpace(steadyInset)
        guard visible != railShown else { return }
        railShown = visible
        guard let activeRail else { return }
        activeRail.isUserInteractionEnabled = visible
        activeRail.accessibilityElementsHidden = !visible
        let change = {
            activeRail.alpha = visible ? 1 : 0
            activeRail.transform = visible ? .identity : CGAffineTransform(translationX: -75, y: 0)
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                springDuration: 0.34,
                bounce: 0.08,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: change
            )
        } else {
            change()
        }
    }

    override func updateAccount(name: String?, avatarPath: String?, labels: [String]) {
        latestAccountName = name
        latestTabLabels = labels
        guard let path = avatarPath, !path.isEmpty else {
            avatarLoadTask?.cancel()
            avatarLoadTask = nil
            avatarLoadGeneration &+= 1
            self.avatarPath = nil
            self.avatarSignature = nil
            self.cachedAvatarImage = nil
            railView?.configureAccount(name: name, avatar: nil, labels: labels)
            return
        }

        let reuseCurrentImage = (self.avatarPath == path)
        self.avatarPath = path
        if !reuseCurrentImage {
            cachedAvatarImage = nil
            avatarSignature = nil
        }
        railView?.configureAccount(name: name, avatar: cachedAvatarImage, labels: labels)

        // Defer decoding the floating rail avatar on ordinary candybar iPhones / folded outer screens
        // until the rail is actually instantiated on a wide canvas.
        guard railView != nil || usesFloatingRail else { return }

        avatarLoadTask?.cancel()
        avatarLoadGeneration &+= 1
        let generation = avatarLoadGeneration
        let existingSignature = avatarSignature
        let hasCachedImage = (cachedAvatarImage != nil)
        let maxPixelSize = Int(ceil(50 * max(traitCollection.displayScale, 2.0) * 2.0))

        avatarLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let newSignature = AvatarFileSignature(
                path: path,
                modificationDate: attrs?[.modificationDate] as? Date,
                fileSize: (attrs?[.size] as? NSNumber)?.intValue
            )
            if hasCachedImage && existingSignature == newSignature {
                return
            }
            guard !Task.isCancelled else { return }
            let decoded = Self.decodeAvatarImage(atPath: path, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.avatarLoadGeneration == generation else { return }
                self.avatarSignature = newSignature
                self.cachedAvatarImage = decoded
                self.railView?.configureAccount(
                    name: self.latestAccountName,
                    avatar: decoded,
                    labels: self.latestTabLabels
                )
            }
        }
    }

    private nonisolated static func decodeAvatarImage(atPath path: String, maxPixelSize: Int) -> UIImage? {
        let url = URL(fileURLWithPath: path)
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cgImage)
            }
        }
        return UIImage(contentsOfFile: path)?.preparingForDisplay()
    }
}
