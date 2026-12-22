import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Lightweight Subset Rounded Font Loader (SIL OFL 1.1 Resource Han Rounded)

// 用户决策：3.0 顶部分页栏采用「白/纯黑渐进式模糊、粗体圆体字、顶部居中紧凑（iPhone 与 iPad 均居中）、选中变主题色、零硬边缘」；
// 中文/日文/韩文字形使用轻量子集圆体字（Resource Han Rounded Bold，SIL OFL 1.1，约 46 KB），英文走系统原生 SF Pro Rounded Bold。
enum PixAPRoundedTabFont {
    private static let bundledPostScriptName = "Resource-Han-Rounded-CN-Bold"
    private static let bundledResourceName = "PixAPRoundedTabs-Bold"
    private static let registrationLock = NSLock()
    private static var didAttemptRegistration = false

    private static func registerBundledFontIfNeeded() {
        registrationLock.lock()
        defer { registrationLock.unlock() }
        guard !didAttemptRegistration else { return }
        didAttemptRegistration = true
        guard UIFont(name: bundledPostScriptName, size: 17) == nil else { return }
        let bundles: [Bundle] = [Bundle.main, Bundle(for: ProgressiveBlurTopTabBar.self)]
        for bundle in bundles {
            if let url = bundle.url(forResource: bundledResourceName, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                return
            }
        }
    }

    static func bold(ofSize size: CGFloat, language: AppLanguage = PixAPRuntime.shared.settings.language) -> UIFont {
        if language == .enUS {
            return systemRoundedBold(ofSize: size)
        }
        registerBundledFontIfNeeded()
        if let custom = UIFont(name: bundledPostScriptName, size: size) {
            return custom
        }
        return systemRoundedBold(ofSize: size)
    }

    static func systemRoundedBold(ofSize size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        if let desc = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: desc, size: size)
        }
        return base
    }

    static func swiftUIBold(size: CGFloat, language: AppLanguage = PixAPRuntime.shared.settings.language) -> Font {
        if language == .enUS {
            return .system(size: size, weight: .bold, design: .rounded)
        }
        registerBundledFontIfNeeded()
        if UIFont(name: bundledPostScriptName, size: size) != nil {
            return .custom(bundledPostScriptName, size: size)
        }
        return .system(size: size, weight: .bold, design: .rounded)
    }
}

// MARK: - Progressive Blur Top Tab Bar (Zero Hard Edge)

/// Button with expanded touch area so tapping near compact top-bar titles never misses.
private final class ExpandedHitTabButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -12, dy: -8).contains(point)
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.62 : 1.0
        }
    }
}

/// 3.0 top-level navigation header with native iOS 26/27 `.soft` progressive blur,
/// soft canvas-matched top scrim (pure OLED black in Dark mode, grouped light in Light mode),
/// compact centered bold rounded tabs, and optional floating leading/trailing accessory slots.
@MainActor
final class ProgressiveBlurTopTabBar: UIView {
    static let barContentHeight: CGFloat = 40
    static let bottomFeatherExtension: CGFloat = 10

    private let edgeInteraction = UIScrollEdgeElementContainerInteraction()
    private let scrimGradientLayer = CAGradientLayer()
    private let contentRow = UIView()
    private let tabStack = UIStackView()
    private let leadingSlot = UIView()
    private let trailingSlot = UIView()

    private var tabButtons: [UIButton] = []
    private var titles: [String] = []
    private(set) var selectedIndex: Int = 0
    private var currentLanguage: AppLanguage = PixAPRuntime.shared.settings.language
    private var isInteractiveSwiping = false
    private weak var attachedScrollView: UIScrollView?
    private weak var leadingAccessoryView: UIView?
    private weak var trailingAccessoryView: UIView?

    private var contentTopConstraint: NSLayoutConstraint?
    private var stackLeadingConstraint: NSLayoutConstraint?
    private var stackTrailingConstraint: NSLayoutConstraint?
    private var lastAppliedTopSafeInset: CGFloat = -1

    /// Invoked whenever the user taps a tab (only fires on user selection or explicit `select`).
    var onSelectTab: ((Int) -> Void)?
    /// Invoked when the user taps the already-selected tab (e.g. scroll-to-top).
    var onReselectCurrentTab: ((Int) -> Void)?

    /// Total recommended vertical space from the view's top (including safe area top inset)
    /// to the start of visible scroll content below the centered tab titles.
    var preferredVisibleHeight: CGFloat {
        max(0, lastAppliedTopSafeInset) + Self.barContentHeight
    }

    init(titles: [String] = []) {
        super.init(frame: .zero)
        buildHierarchy()
        if !titles.isEmpty {
            configure(titles: titles, selectedIndex: 0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(titles:)")
    }

    // MARK: - Public API

    func configure(
        titles newTitles: [String],
        selectedIndex newIndex: Int = 0,
        language: AppLanguage = PixAPRuntime.shared.settings.language
    ) {
        let clamped = newTitles.isEmpty ? 0 : min(max(0, newIndex), newTitles.count - 1)
        let needsRebuild = newTitles != titles || language != currentLanguage
        currentLanguage = language
        if needsRebuild {
            titles = newTitles
            selectedIndex = clamped
            rebuildButtons()
        } else if clamped != selectedIndex {
            selectedIndex = clamped
            applyTabAppearance(animated: false)
        }
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        guard !titles.isEmpty else { return }
        let clamped = min(max(0, index), titles.count - 1)
        isInteractiveSwiping = false
        guard clamped != selectedIndex else {
            applyTabAppearance(animated: animated)
            return
        }
        selectedIndex = clamped
        applyTabAppearance(animated: animated)
    }

    /// Binds native iOS 26/27 `.soft` progressive blur to the currently active scroll view.
    func attach(to scrollView: UIScrollView?) {
        guard attachedScrollView !== scrollView else { return }
        attachedScrollView = scrollView
        if let scrollView {
            scrollView.topEdgeEffect.isHidden = false
            scrollView.topEdgeEffect.style = .soft
        }
        edgeInteraction.scrollView = scrollView
    }

    /// Updates safe-area top padding so the tab bar hugs the status bar cleanly across rotation/iPad split.
    func updateTopSafeAreaInset(_ topInset: CGFloat) {
        let resolved = max(0, topInset)
        guard abs(resolved - lastAppliedTopSafeInset) > 0.5 else { return }
        lastAppliedTopSafeInset = resolved
        contentTopConstraint?.constant = resolved
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func setLeadingAccessory(_ view: UIView?) {
        leadingAccessoryView?.removeFromSuperview()
        leadingAccessoryView = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        leadingSlot.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingSlot.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: leadingSlot.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: leadingSlot.centerYAnchor),
            view.topAnchor.constraint(greaterThanOrEqualTo: leadingSlot.topAnchor),
            view.bottomAnchor.constraint(lessThanOrEqualTo: leadingSlot.bottomAnchor),
        ])
    }

    func setTrailingAccessory(_ view: UIView?) {
        trailingAccessoryView?.removeFromSuperview()
        trailingAccessoryView = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        trailingSlot.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: trailingSlot.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingSlot.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: trailingSlot.centerYAnchor),
            view.topAnchor.constraint(greaterThanOrEqualTo: trailingSlot.topAnchor),
            view.bottomAnchor.constraint(lessThanOrEqualTo: trailingSlot.bottomAnchor),
        ])
    }

    /// Smoothly interpolates active/neighbor title color and subtle emphasis during horizontal sub-tab swipe.
    func setInteractiveSwipeProgress(_ progress: CGFloat) {
        guard tabButtons.indices.contains(selectedIndex) else { return }
        isInteractiveSwiping = true
        let clamped = min(max(progress, -1), 1)
        let delta = clamped > 0 ? 1 : (clamped < 0 ? -1 : 0)
        let neighbor = selectedIndex + delta
        let t = abs(clamped)
        let activeColor = resolvedActiveColor()
        let inactiveColor = resolvedInactiveColor()

        for (idx, btn) in tabButtons.enumerated() {
            let weight: CGFloat
            if idx == selectedIndex {
                weight = delta != 0 && tabButtons.indices.contains(neighbor) ? (1 - t) : 1
            } else if idx == neighbor && delta != 0 {
                weight = t
            } else {
                weight = 0
            }
            btn.setTitleColor(Self.interpolateColor(from: inactiveColor, to: activeColor, t: weight), for: .normal)
            btn.transform = .identity
        }
    }

    func endInteractiveSwipe(commitToIndex: Int? = nil, animated: Bool = true) {
        isInteractiveSwiping = false
        if let idx = commitToIndex {
            setSelectedIndex(idx, animated: animated)
        } else {
            applyTabAppearance(animated: animated)
        }
    }

    // MARK: - Layout & Appearance

    override var intrinsicContentSize: CGSize {
        CGSize(
            width: UIView.noIntrinsicMetric,
            height: max(0, lastAppliedTopSafeInset) + Self.barContentHeight + Self.bottomFeatherExtension
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimGradientLayer.frame = bounds
        CATransaction.commit()

        let isWide = bounds.width >= 600
        let targetSpacing: CGFloat = isWide ? 24 : 18
        if abs(tabStack.spacing - targetSpacing) > 0.5 {
            tabStack.spacing = targetSpacing
            updateButtonFonts(isWide: isWide)
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        if !isInteractiveSwiping {
            applyTabAppearance(animated: false)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, bounds.contains(point) else { return nil }
        let hit = super.hitTest(point, with: event)
        if hit !== self && hit !== contentRow && hit !== tabStack && hit !== leadingSlot && hit !== trailingSlot {
            return hit
        }
        // Inside the active header row (excluding feathered bottom blur), route taps near the tab stack
        // to the closest tab button so slightly off-center taps never fall through to the feed underneath.
        let ptInRow = convert(point, to: contentRow)
        guard contentRow.bounds.insetBy(dx: 0, dy: -4).contains(ptInRow), !tabButtons.isEmpty else {
            return nil
        }
        let expandedStackFrame = tabStack.frame.insetBy(dx: -14, dy: -6)
        guard expandedStackFrame.contains(ptInRow) else { return nil }
        var nearest: UIButton?
        var minDist = CGFloat.greatestFiniteMagnitude
        for btn in tabButtons {
            let centerInRow = contentRow.convert(CGPoint(x: btn.bounds.midX, y: btn.bounds.midY), from: btn)
            let d = abs(centerInRow.x - ptInRow.x)
            if d < minDist {
                minDist = d
                nearest = btn
            }
        }
        return nearest
    }

    // MARK: - Private Construction

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false

        scrimGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimGradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrimGradientLayer.locations = [0.0, 0.42, 0.76, 1.0]
        layer.addSublayer(scrimGradientLayer)
        updateScrimColors()

        edgeInteraction.edge = .top
        addInteraction(edgeInteraction)

        contentRow.translatesAutoresizingMaskIntoConstraints = false
        contentRow.backgroundColor = .clear
        addSubview(contentRow)

        leadingSlot.translatesAutoresizingMaskIntoConstraints = false
        leadingSlot.backgroundColor = .clear
        contentRow.addSubview(leadingSlot)

        trailingSlot.translatesAutoresizingMaskIntoConstraints = false
        trailingSlot.backgroundColor = .clear
        contentRow.addSubview(trailingSlot)

        tabStack.axis = .horizontal
        tabStack.alignment = .center
        tabStack.distribution = .equalSpacing
        tabStack.spacing = 18
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        contentRow.addSubview(tabStack)

        let topC = contentRow.topAnchor.constraint(equalTo: topAnchor, constant: 0)
        contentTopConstraint = topC
        let leadC = tabStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingSlot.trailingAnchor, constant: 8)
        leadC.priority = .defaultHigh
        stackLeadingConstraint = leadC
        let trailC = tabStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingSlot.leadingAnchor, constant: -8)
        trailC.priority = .defaultHigh
        stackTrailingConstraint = trailC

        // 用户决策：顶部分页栏在 iPhone 与 iPad 上均严格居中。
        let centerC = tabStack.centerXAnchor.constraint(equalTo: contentRow.centerXAnchor)
        centerC.priority = .required

        NSLayoutConstraint.activate([
            topC,
            contentRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentRow.heightAnchor.constraint(equalToConstant: Self.barContentHeight),
            contentRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.bottomFeatherExtension),

            leadingSlot.leadingAnchor.constraint(equalTo: contentRow.leadingAnchor, constant: 14),
            leadingSlot.centerYAnchor.constraint(equalTo: contentRow.centerYAnchor),
            leadingSlot.heightAnchor.constraint(lessThanOrEqualToConstant: Self.barContentHeight),

            trailingSlot.trailingAnchor.constraint(equalTo: contentRow.trailingAnchor, constant: -14),
            trailingSlot.centerYAnchor.constraint(equalTo: contentRow.centerYAnchor),
            trailingSlot.heightAnchor.constraint(lessThanOrEqualToConstant: Self.barContentHeight),

            centerC,
            leadC,
            trailC,
            tabStack.centerYAnchor.constraint(equalTo: contentRow.centerYAnchor),
            tabStack.topAnchor.constraint(greaterThanOrEqualTo: contentRow.topAnchor),
            tabStack.bottomAnchor.constraint(lessThanOrEqualTo: contentRow.bottomAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateScrimColors()
            self.applyButtonHaloShadows()
            if !self.isInteractiveSwiping {
                self.applyTabAppearance(animated: false)
            }
        }
    }

    private func rebuildButtons() {
        for btn in tabButtons {
            tabStack.removeArrangedSubview(btn)
            btn.removeFromSuperview()
        }
        tabButtons.removeAll(keepingCapacity: true)

        let isWide = bounds.width >= 600
        let font = PixAPRoundedTabFont.bold(ofSize: isWide ? 18 : 17, language: currentLanguage)
        for (idx, title) in titles.enumerated() {
            let btn = ExpandedHitTabButton(type: .custom)
            btn.tag = idx
            btn.setTitle(title, for: .normal)
            btn.titleLabel?.font = font
            btn.titleLabel?.lineBreakMode = .byTruncatingTail
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.titleLabel?.minimumScaleFactor = 0.84
            btn.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
            btn.isPointerInteractionEnabled = true
            btn.accessibilityLabel = title
            btn.addTarget(self, action: #selector(handleTabTap(_:)), for: .touchUpInside)
            tabStack.addArrangedSubview(btn)
            tabButtons.append(btn)
        }
        applyButtonHaloShadows()
        applyTabAppearance(animated: false)
    }

    private func applyButtonHaloShadows() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let shadowColor = (isDark ? UIColor.black : UIColor.white).cgColor
        let opacity: Float = isDark ? 0.58 : 0.78
        for btn in tabButtons {
            btn.titleLabel?.layer.shadowColor = shadowColor
            btn.titleLabel?.layer.shadowOffset = .zero
            btn.titleLabel?.layer.shadowRadius = 4.5
            btn.titleLabel?.layer.shadowOpacity = opacity
            btn.titleLabel?.layer.masksToBounds = false
        }
    }

    private func updateButtonFonts(isWide: Bool) {
        let font = PixAPRoundedTabFont.bold(ofSize: isWide ? 18 : 17, language: currentLanguage)
        for btn in tabButtons {
            btn.titleLabel?.font = font
        }
    }

    private func applyTabAppearance(animated: Bool) {
        let activeColor = resolvedActiveColor()
        let inactiveColor = resolvedInactiveColor()
        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled

        let apply = {
            for (idx, btn) in self.tabButtons.enumerated() {
                let isSelected = idx == self.selectedIndex
                btn.setTitleColor(isSelected ? activeColor : inactiveColor, for: .normal)
                btn.transform = .identity
                btn.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            }
        }

        if shouldAnimate {
            UIView.animate(springDuration: 0.24, bounce: 0.08, animations: apply)
        } else {
            apply()
        }
    }

    private func updateScrimColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let base: UIColor = isDark ? .black : .pixapGroupedBackground
        let resolved = base.resolvedColor(with: traitCollection)
        // 用户决策：顶部渐进式模糊保持轻薄柔和过渡（避免过早死白/死黑侵占视口），配合自适应深浅色柔光文字阴影兼顾通透感与可读性。
        scrimGradientLayer.colors = [
            resolved.withAlphaComponent(isDark ? 0.86 : 0.88).cgColor,
            resolved.withAlphaComponent(isDark ? 0.58 : 0.62).cgColor,
            resolved.withAlphaComponent(isDark ? 0.16 : 0.18).cgColor,
            resolved.withAlphaComponent(0.0).cgColor,
        ]
    }

    private func resolvedActiveColor() -> UIColor {
        tintColor ?? AppleThemeTokens.pixivBlue
    }

    private func resolvedInactiveColor() -> UIColor {
        UIColor.secondaryLabel.resolvedColor(with: traitCollection).withAlphaComponent(0.76)
    }

    private static func interpolateColor(from: UIColor, to: UIColor, t: CGFloat) -> UIColor {
        let k = min(max(t, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else {
            return k >= 0.5 ? to : from
        }
        return UIColor(
            red: r1 + (r2 - r1) * k,
            green: g1 + (g2 - g1) * k,
            blue: b1 + (b2 - b1) * k,
            alpha: a1 + (a2 - a1) * k
        )
    }

    @objc private func handleTabTap(_ sender: UIButton) {
        let idx = sender.tag
        guard titles.indices.contains(idx) else { return }
        if idx == selectedIndex {
            onReselectCurrentTab?(idx)
            return
        }
        if PixAPHaptics.isEnabled {
            PixAPHaptics.selection()
        }
        selectedIndex = idx
        applyTabAppearance(animated: true)
        onSelectTab?(idx)
    }
}
