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
    private let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
    private let filledSymbols = ["house.fill", "chart.bar.fill", "heart.fill", "magnifyingglass", "ellipsis"]

    private static let railWidth: CGFloat = 58
    private static let itemHeight: CGFloat = 50
    private static let trackPadding: CGFloat = 5
    private static let avatarGap: CGFloat = 10
    private static let avatarSize: CGFloat = 50

    private let glassContainer: UIVisualEffectView
    private let trackGlassView: UIVisualEffectView
    private let restingPillView = UIView()
    private let activeGlassLens: UIVisualEffectView
    private var iconViews: [UIImageView] = []

    private let avatarGlassView: UIVisualEffectView
    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()

    private let feedback = UISelectionFeedbackGenerator()
    private var selectedIndex: Int = 0
    private var titles: [String] = Array(repeating: "", count: 5)
    private var hasAccount = false
    private var isFingerDown = false
    private var didChangeSelectionDuringTouch = false
    private var continuousBubbleCenterY: CGFloat?
    private var lastTouchY: CGFloat = 0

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

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false

        glassContainer.frame = bounds
        glassContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glassContainer.clipsToBounds = false
        addSubview(glassContainer)

        trackGlassView.cornerConfiguration = .capsule()
        trackGlassView.clipsToBounds = false
        glassContainer.contentView.addSubview(trackGlassView)

        // Subtle resting selection indicator inside the track when idle.
        restingPillView.layer.cornerCurve = .continuous
        restingPillView.isUserInteractionEnabled = false
        trackGlassView.contentView.addSubview(restingPillView)

        for _ in symbols.indices {
            let iv = UIImageView()
            iv.contentMode = .center
            iv.isUserInteractionEnabled = false
            iconViews.append(iv)
            trackGlassView.contentView.addSubview(iv)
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
        avatarGlassView.contentView.addSubview(avatarImageView)

        avatarButton.backgroundColor = .clear
        avatarButton.isPointerInteractionEnabled = true
        avatarButton.addTarget(self, action: #selector(handleProfileTap), for: .touchUpInside)
        avatarGlassView.contentView.addSubview(avatarButton)

        addInteraction(UIPointerInteraction(delegate: self))
        updateVisualState(animated: false)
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
        updateVisualState(animated: animated)
    }

    func configureAccount(name: String?, avatar: UIImage?, labels: [String]?) {
        if let labels, labels.count == symbols.count {
            titles = labels
        }
        let showAccount = (name != nil && !(name?.isEmpty ?? true))
        if showAccount != hasAccount {
            hasAccount = showAccount
            avatarGlassView.isHidden = !showAccount
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
        avatarButton.accessibilityLabel = name
        if let avatar {
            avatarImageView.image = avatar
            avatarImageView.contentMode = .scaleAspectFill
        } else {
            avatarImageView.image = UIImage(systemName: "person.crop.circle")
            avatarImageView.contentMode = .scaleAspectFit
        }
    }

    private func updateVisualState(animated: Bool) {
        let accent = tintColor ?? .systemBlue
        if let lensEffect = activeGlassLens.effect as? UIGlassEffect {
            lensEffect.tintColor = accent.withAlphaComponent(0.18)
        }

        let applyBlock = {
            self.restingPillView.backgroundColor = accent.withAlphaComponent(self.isFingerDown ? 0.06 : 0.16)
            self.activeGlassLens.alpha = self.isFingerDown ? 1.0 : 0.0

            for (i, iv) in self.iconViews.enumerated() {
                let isSelected = (i == self.selectedIndex)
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
        let loc = touch.location(in: trackGlassView)
        lastTouchY = loc.y
        isFingerDown = true
        didChangeSelectionDuringTouch = false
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
        if let touch = touches.first {
            let loc = touch.location(in: trackGlassView)
            let idx = indexForY(loc.y)
            if idx != selectedIndex {
                selectedIndex = idx
                if PixAPHaptics.isEnabled { feedback.selectionChanged() }
                onSelectTab?(idx)
            } else if !didChangeSelectionDuringTouch {
                // Only notify on release when tapping the already-selected tab
                // without gliding to another tab, matching iPhone's UITabBar reselect.
                onSelectTab?(selectedIndex)
            }
        }
        finishTouchInteraction()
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
        let indexChanged = hovered != selectedIndex
        if indexChanged {
            selectedIndex = hovered
            didChangeSelectionDuringTouch = true
            if PixAPHaptics.isEnabled { feedback.selectionChanged() }
            onSelectTab?(hovered)
        }

        if animated || indexChanged {
            updateVisualState(animated: true)
        } else {
            layoutSelectionIndicators(velocityY: velocityY)
        }
    }

    private func finishTouchInteraction() {
        isFingerDown = false
        didChangeSelectionDuringTouch = false
        continuousBubbleCenterY = nil
        updateVisualState(animated: true)
    }

    @objc private func handleProfileTap() {
        PixAPHaptics.impact(.light)
        onTapProfile?()
    }
}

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
    private let railView = NativeLiquidGlassRailView()
    private var avatarPath: String?
    private var cachedAvatarImage: UIImage?
    private var railShown = false
    private var compactOverride = false
    private static let railWidth: CGFloat = 58
    private static let railMargin: CGFloat = 11
    override var usesFloatingRail: Bool { isViewLoaded && view.bounds.width >= 600 }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Reset `railShown` because `super.viewDidLoad()` invokes `refreshNavigation(animated: false)`
        // before `railView` is added to the hierarchy; syncing again at the end ensures the
        // floating Liquid Glass rail is visible on frame 0!
        railShown = false
        railView.alpha = 0
        railView.transform = CGAffineTransform(translationX: -75, y: 0)
        railView.isUserInteractionEnabled = false
        railView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(railView)
        NSLayoutConstraint.activate([
            railView.leftAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leftAnchor, constant: Self.railMargin),
            railView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            railView.widthAnchor.constraint(equalToConstant: Self.railWidth),
        ])
        railView.onSelectTab = { [weak self] index in
            self?.select(index)
        }
        railView.onTapProfile = { [weak self] in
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
        railView.setSelection(min(max(0, PixAPRuntime.shared.settings.welcomeTabIndex), 4), animated: false)
        refreshNavigation(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        // 用户决策：iPad / Mac 壳层复用基类 `PhoneTabShellController.viewDidAppear` 的按频率启动更新检查逻辑。
        super.viewDidAppear(animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let compact = !usesFloatingRail
        if compactOverride != compact {
            compactOverride = compact
            traitOverrides.horizontalSizeClass = compact ? .compact : .unspecified
        }
        refreshNavigation(animated: view.window != nil)
        view.bringSubviewToFront(railView)
    }

    override func select(_ index: Int) {
        super.select(index)
        railView.setSelection(index, animated: view.window != nil)
    }

    override func refreshNavigation(animated: Bool) {
        super.refreshNavigation(animated: animated)
        let visible = usesFloatingRail && chromeVisible
        let steadyInset = usesFloatingRail ? view.safeAreaInsets.left + Self.railWidth + 2 * Self.railMargin : 0
        reserveRailSpace(steadyInset)
        guard visible != railShown else { return }
        railShown = visible
        railView.isUserInteractionEnabled = visible
        railView.accessibilityElementsHidden = !visible
        let change = {
            self.railView.alpha = visible ? 1 : 0
            self.railView.transform = visible ? .identity : CGAffineTransform(translationX: -75, y: 0)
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
        if self.avatarPath != avatarPath {
            self.avatarPath = avatarPath
            cachedAvatarImage = avatarPath.flatMap(UIImage.init(contentsOfFile:))
        }
        railView.configureAccount(name: name, avatar: cachedAvatarImage, labels: labels)
    }
}
