import PixAPCore
import UIKit

/// Single-row Liquid Glass header for the ranking screen.
///
/// The ranking titles are rendered by the single-layer Liquid Glass
/// `LiquidGlassSegmentedControl` placed inside a horizontal scroll view.
/// The trailing actions live in a single circular glass button, and the bar never
/// grows into a second row, no matter how many ranking modes are supplied or how
/// narrow the screen is.
final class RankingHeaderBar: UIView {
    static let preferredHeight: CGFloat = 56

    /// Native segmented controls are 40pt tall in the 56pt bar, leaving 8pt above
    /// and below the glass track.
    private static let segmentedHeight: CGFloat = 40

    /// Extra inset applied to the leading edge of the scrolling segmented control.
    /// iPad uses this to clear the floating sidebar navigation rail.
    var leadingContentInset: CGFloat = 0 {
        didSet {
            guard leadingContentInset != oldValue else { return }
            scrollLeadingConstraint?.constant = leadingContentInset
            setNeedsLayout()
        }
    }

    var onSelectIndex: ((Int) -> Void)?
    var onPickDate: (() -> Void)?
    var onResetDate: (() -> Void)?
    var onEditModes: (() -> Void)?

    static weak var activeMenuAnchor: UIView?
    var menuAnchorView: UIView { menuButton }
    var swipeSegmentedControl: LiquidGlassSegmentedControl { segmentedControl }

    private let scrollView = UIScrollView()
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let segmentedControl = LiquidGlassSegmentedControl()
    private let menuButton = UIButton(type: .system)

    private var dateMenuTitle = ""
    private var resetDateMenuTitle: String?
    private var editModesMenuTitle = ""
    private var currentTitles: [String] = []
    private var scrollLeadingConstraint: NSLayoutConstraint?
    private var lastLayoutWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.preferredHeight)
    }

    // MARK: - Public API

    func configure(
        titles: [String],
        selectedIndex: Int,
        dateMenuTitle: String,
        editModesMenuTitle: String,
        resetDateMenuTitle: String? = nil
    ) {
        self.dateMenuTitle = dateMenuTitle
        self.resetDateMenuTitle = resetDateMenuTitle
        self.editModesMenuTitle = editModesMenuTitle
        rebuildMenu()

        let isEmpty = titles.isEmpty
        scrollView.isHidden = isEmpty
        segmentedControl.isHidden = isEmpty

        guard !isEmpty else {
            currentTitles = []
            selectedSegmentScrollingEnabled = false
            segmentedControl.removeAllSegments()
            segmentedControl.selectedSegmentIndex = UISegmentedControl.noSegment
            selectedSegmentScrollingEnabled = true
            scrollView.setContentOffset(.zero, animated: false)
            return
        }

        let clamped = min(max(selectedIndex, 0), titles.count - 1)
        if titles != currentTitles {
            currentTitles = titles
            // Content is about to be replaced; never leave the old segment's scroll
            // offset pointing at content that no longer exists.
            selectedSegmentScrollingEnabled = false
            defer { selectedSegmentScrollingEnabled = true }

            segmentedControl.removeAllSegments()
            for (index, title) in titles.enumerated() {
                segmentedControl.insertSegment(withTitle: title, at: index, animated: false)
            }
            segmentedControl.selectedSegmentIndex = clamped

            // The control's intrinsic size changes with its segments, so let Auto
            // Layout settle before centering the selected segment.
            setNeedsLayout()
            layoutIfNeeded()
            scrollToSelectedSegment(animated: false)
        } else if segmentedControl.selectedSegmentIndex != clamped {
            selectedSegmentScrollingEnabled = false
            segmentedControl.selectedSegmentIndex = clamped
            selectedSegmentScrollingEnabled = true
            scrollToSelectedSegment(animated: false)
        }
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        guard index >= 0,
              index < segmentedControl.numberOfSegments,
              index != segmentedControl.selectedSegmentIndex else { return }
        selectedSegmentScrollingEnabled = false
        segmentedControl.setSelectedIndex(index, animated: animated)
        selectedSegmentScrollingEnabled = true
        scrollToSelectedSegment(animated: animated)
    }

    // MARK: - Setup

    private func setup() {
        backgroundColor = .clear
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        setContentCompressionResistancePriority(.defaultHigh, for: .vertical)

        let heightConstraint = heightAnchor.constraint(equalToConstant: Self.preferredHeight)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .normal
        scrollView.layer.cornerRadius = Self.segmentedHeight / 2
        scrollView.layer.cornerCurve = .continuous
        scrollView.clipsToBounds = true

        // 铁律：使用单层真液态玻璃 LiquidGlassSegmentedControl，避免退回平面灰底或双层玻璃套壳。
        segmentedControl.preferredControlHeight = Self.segmentedHeight
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.apportionsSegmentWidthsByContent = true
        segmentedControl.setContentHuggingPriority(.required, for: .horizontal)
        segmentedControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        segmentedControl.addTarget(self, action: #selector(handleSegmentChanged), for: .valueChanged)

        var menuConfiguration = UIButton.Configuration.glass()
        menuConfiguration.cornerStyle = .capsule
        menuConfiguration.image = UIImage(systemName: "ellipsis")
        menuConfiguration.baseForegroundColor = .label
        menuConfiguration.contentInsets = .zero
        menuButton.configuration = menuConfiguration
        menuButton.applyLiquidGlassButtonStyle()
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.showsMenuAsPrimaryAction = true

        scrollView.addSubview(segmentedControl)
        addSubview(scrollView)
        addSubview(menuButton)

        let safe = safeAreaLayoutGuide
        let scrollLeading = scrollView.leadingAnchor.constraint(
            equalTo: safe.leadingAnchor,
            constant: leadingContentInset
        )
        scrollLeadingConstraint = scrollLeading

        NSLayoutConstraint.activate([
            scrollLeading,
            scrollView.centerYAnchor.constraint(equalTo: centerYAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: Self.segmentedHeight),
            scrollView.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -8),

            menuButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            menuButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 44),
            menuButton.heightAnchor.constraint(equalToConstant: 44),
            menuButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            menuButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),

            // The segmented control directly defines the scrollable content width.
            segmentedControl.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            segmentedControl.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: Self.segmentedHeight),
            segmentedControl.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor),
            scrollView.contentLayoutGuide.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    private func rebuildMenu() {
        var actions: [UIAction] = [
            UIAction(title: dateMenuTitle, image: UIImage(systemName: "calendar")) { [weak self] _ in
                Self.activeMenuAnchor = self?.menuButton
                self?.onPickDate?()
            }
        ]
        if let resetTitle = resetDateMenuTitle, !resetTitle.isEmpty {
            actions.append(
                UIAction(
                    title: resetTitle,
                    image: UIImage(systemName: "arrow.uturn.backward.circle")
                ) { [weak self] _ in
                    Self.activeMenuAnchor = self?.menuButton
                    self?.onResetDate?()
                }
            )
        }
        actions.append(
            UIAction(
                title: editModesMenuTitle,
                image: UIImage(systemName: "slider.horizontal.3")
            ) { [weak self] _ in
                Self.activeMenuAnchor = self?.menuButton
                self?.onEditModes?()
            }
        )
        menuButton.menu = UIMenu(children: actions)
        menuButton.accessibilityLabel = PixAPL10n.text("more", language: PixAPRuntime.shared.settings.language, fallback: "更多")
    }

    // MARK: - Selection

    @objc private func handleSegmentChanged() {
        guard selectedSegmentScrollingEnabled else { return }
        let index = segmentedControl.selectedSegmentIndex
        guard index >= 0, index < segmentedControl.numberOfSegments else { return }

        PixAPHaptics.selection()
        scrollToSelectedSegment(animated: true)
        onSelectIndex?(index)
    }

    /// Guards against `.valueChanged` being delivered while `configure(...)` is
    /// rebuilding the segments programmatically.
    private var selectedSegmentScrollingEnabled = true

    /// Keeps the selected segment centered in the visible portion of the scroll
    /// view. The control itself is only as wide as its content, so this both
    /// reveals far-away modes and smoothly follows programmatic selection.
    private func scrollToSelectedSegment(animated: Bool) {
        let index = segmentedControl.selectedSegmentIndex
        guard index >= 0, index < segmentedControl.numberOfSegments else { return }
        guard !scrollView.isHidden, scrollView.bounds.width > 0 else { return }

        segmentedControl.layoutIfNeeded()

        guard let centerX = segmentCenterX(at: index) else { return }
        let viewportWidth = scrollView.bounds.width
        let target = CGRect(
            x: centerX - viewportWidth / 2,
            y: 0,
            width: viewportWidth,
            height: max(segmentedControl.bounds.height, 1)
        )
        scrollView.scrollRectToVisible(target, animated: animated)
    }

    private func segmentCenterX(at index: Int) -> CGFloat? {
        if let midX = segmentedControl.segmentMidX(at: index) {
            return segmentedControl.convert(CGPoint(x: midX, y: segmentedControl.bounds.midY), to: scrollView).x
        }
        return nil
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        if abs(bounds.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = bounds.width
            scrollToSelectedSegment(animated: false)
        }
    }
}
