import UIKit

/// Single-row Liquid Glass header for the ranking screen.
///
/// The ranking titles are rendered by a native `UISegmentedControl` placed inside
/// a horizontal scroll view: on iOS 26/27 the system control already provides the
/// full Liquid Glass track plus the interactive pressed/dragged bubble feedback,
/// so the bar deliberately avoids any hand-built capsule or selection views.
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
    var onEditModes: (() -> Void)?

    static weak var activeMenuAnchor: UIView?
    var menuAnchorView: UIView { menuButton }

    private let scrollView = UIScrollView()
    private let segmentGlassContainer = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let segmentedControl = UISegmentedControl()
    private let menuButton = UIButton(type: .system)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    private var dateMenuTitle = ""
    private var editModesMenuTitle = ""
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

    func configure(titles: [String], selectedIndex: Int, dateMenuTitle: String, editModesMenuTitle: String) {
        self.dateMenuTitle = dateMenuTitle
        self.editModesMenuTitle = editModesMenuTitle
        rebuildMenu()
        // Content is about to be replaced; never leave the old segment's scroll
        // offset pointing at content that no longer exists.
        selectedSegmentScrollingEnabled = false
        defer { selectedSegmentScrollingEnabled = true }

        segmentedControl.removeAllSegments()
        for (index, title) in titles.enumerated() {
            segmentedControl.insertSegment(withTitle: title, at: index, animated: false)
        }

        let isEmpty = titles.isEmpty
        scrollView.isHidden = isEmpty
        segmentedControl.isHidden = isEmpty

        guard !isEmpty else {
            segmentedControl.selectedSegmentIndex = UISegmentedControl.noSegment
            scrollView.setContentOffset(.zero, animated: false)
            return
        }

        let clamped = min(max(selectedIndex, 0), titles.count - 1)
        segmentedControl.selectedSegmentIndex = clamped

        // The control's intrinsic size changes with its segments, so let Auto
        // Layout settle before centering the selected segment.
        setNeedsLayout()
        layoutIfNeeded()
        scrollToSelectedSegment(animated: false)
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        guard index >= 0,
              index < segmentedControl.numberOfSegments,
              index != segmentedControl.selectedSegmentIndex else { return }

        segmentedControl.selectedSegmentIndex = index
        selectionFeedback.selectionChanged()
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

        // Wrap the native segmented control in a real UIGlassEffect capsule so
        // it carries full Liquid Glass refraction over the scrolling waterfall
        // while keeping iOS 26/27's native pressed/dragged bubble feedback.
        segmentGlassContainer.translatesAutoresizingMaskIntoConstraints = false
        segmentGlassContainer.cornerConfiguration = .capsule()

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
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.showsMenuAsPrimaryAction = true

        segmentGlassContainer.contentView.addSubview(segmentedControl)
        scrollView.addSubview(segmentGlassContainer)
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
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            scrollView.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -8),

            menuButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            menuButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 44),
            menuButton.heightAnchor.constraint(equalToConstant: 44),
            menuButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            menuButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),

            // The glass capsule hugs the segmented control inside the scroll view.
            segmentGlassContainer.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            segmentGlassContainer.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            segmentGlassContainer.heightAnchor.constraint(equalToConstant: Self.segmentedHeight),
            segmentGlassContainer.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor),
            scrollView.contentLayoutGuide.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            segmentedControl.leadingAnchor.constraint(equalTo: segmentGlassContainer.contentView.leadingAnchor),
            segmentedControl.trailingAnchor.constraint(equalTo: segmentGlassContainer.contentView.trailingAnchor),
            segmentedControl.topAnchor.constraint(equalTo: segmentGlassContainer.contentView.topAnchor),
            segmentedControl.bottomAnchor.constraint(equalTo: segmentGlassContainer.contentView.bottomAnchor),
        ])
    }

    private func rebuildMenu() {
        let dateAction = UIAction(title: dateMenuTitle, image: UIImage(systemName: "calendar")) { [weak self] _ in
            Self.activeMenuAnchor = self?.menuButton
            self?.onPickDate?()
        }
        let modesAction = UIAction(
            title: editModesMenuTitle,
            image: UIImage(systemName: "slider.horizontal.3")
        ) { [weak self] _ in
            Self.activeMenuAnchor = self?.menuButton
            self?.onEditModes?()
        }
        menuButton.menu = UIMenu(children: [dateAction, modesAction])
    }

    // MARK: - Selection

    @objc private func handleSegmentChanged() {
        guard selectedSegmentScrollingEnabled else { return }
        let index = segmentedControl.selectedSegmentIndex
        guard index >= 0, index < segmentedControl.numberOfSegments else { return }

        selectionFeedback.selectionChanged()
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
        if let rects = titleLabelRects(), rects.count == segmentedControl.numberOfSegments {
            return rects[index].midX
        }
        return estimatedSegmentCenterX(at: index)
    }

    /// Finds the system-rendered segment title labels so the selected segment can
    /// be centered precisely, without relying on any private API. Liquid Glass can
    /// mirror a title while it animates, so overlapping duplicates are collapsed.
    private func titleLabelRects() -> [CGRect]? {
        var rects: [CGRect] = []

        func collect(_ view: UIView) {
            for subview in view.subviews {
                if let label = subview as? UILabel,
                   let text = label.text, !text.isEmpty,
                   !label.isHidden, label.alpha > 0.01 {
                    rects.append(label.convert(label.bounds, to: scrollView))
                }
                collect(subview)
            }
        }
        collect(segmentedControl)

        rects.sort { $0.midX < $1.midX }
        var deduplicated: [CGRect] = []
        for rect in rects where (deduplicated.last.map { abs($0.midX - rect.midX) >= 2 } ?? true) {
            deduplicated.append(rect)
        }
        return deduplicated.isEmpty ? nil : deduplicated
    }

    /// Fallback when the system's title labels cannot be inspected: apportion the
    /// control's width by measured text widths (plus typical segment padding).
    private func estimatedSegmentCenterX(at index: Int) -> CGFloat? {
        let count = segmentedControl.numberOfSegments
        guard count > 0 else { return nil }

        let font = (segmentedControl.titleTextAttributes(for: .normal)?[.font] as? UIFont)
            ?? UIFont.preferredFont(forTextStyle: .subheadline)

        let widths: [CGFloat] = (0..<count).map { segment in
            let title = segmentedControl.titleForSegment(at: segment) ?? ""
            return (title as NSString).size(withAttributes: [.font: font]).width + 32
        }
        let total = widths.reduce(0, +)
        guard total > 0, segmentedControl.bounds.width > 0 else { return nil }

        let scale = segmentedControl.bounds.width / total
        let offset = widths.prefix(index).reduce(0, +) * scale
        let center = offset + widths[index] * scale / 2
        return segmentedControl.convert(CGPoint(x: center, y: segmentedControl.bounds.midY), to: scrollView).x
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
