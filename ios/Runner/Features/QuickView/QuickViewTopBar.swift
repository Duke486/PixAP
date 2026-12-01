import Flutter
import UIKit

/// Stationary native Liquid Glass top bar for the Quick View (`速览`) tab.
///
/// Uses genuine `UIGlassEffect` capsules + native `UISegmentedControl` (two rows
/// on iPhone, single row on iPad) so the Quick View tab gets full optical
/// refraction and interactive pressed-bubble feedback with zero `UiKitView`.
final class QuickViewTopBar: UIView {
    private let channel: FlutterMethodChannel

    private let primaryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let primaryControl = UISegmentedControl()

    private let filterGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let filterControl = UISegmentedControl()

    private let stack = UIStackView()
    private(set) var hasConfigured = false
    var onConfigured: (() -> Void)?

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            setNeedsLayout()
        }
    }

    private var stackLeadingConstraint: NSLayoutConstraint!
    private var suppressEvents = false

    init(messenger: FlutterBinaryMessenger) {
        self.channel = FlutterMethodChannel(name: "pixez/quickViewBar", binaryMessenger: messenger)
        super.init(frame: .zero)
        buildView()
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            if call.method == "update", let args = call.arguments as? [String: Any] {
                self.apply(args)
                result(true)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Pass touches outside the glass capsules straight through to Flutter's scroll view.
        let pPrimary = convert(point, to: primaryGlass)
        if !primaryGlass.isHidden && primaryGlass.bounds.insetBy(dx: -6, dy: -6).contains(pPrimary) {
            return true
        }
        let pFilter = convert(point, to: filterGlass)
        if !filterGlass.isHidden && filterGlass.bounds.insetBy(dx: -6, dy: -6).contains(pFilter) {
            return true
        }
        return false
    }

    private func buildView() {
        backgroundColor = .clear

        primaryGlass.translatesAutoresizingMaskIntoConstraints = false
        primaryGlass.cornerConfiguration = .capsule()
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.addTarget(self, action: #selector(handlePrimaryChanged), for: .valueChanged)
        primaryGlass.contentView.addSubview(primaryControl)

        filterGlass.translatesAutoresizingMaskIntoConstraints = false
        filterGlass.cornerConfiguration = .capsule()
        filterControl.translatesAutoresizingMaskIntoConstraints = false
        filterControl.apportionsSegmentWidthsByContent = true
        filterControl.addTarget(self, action: #selector(handleFilterChanged), for: .valueChanged)
        filterGlass.contentView.addSubview(filterControl)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.alignment = .center
        stack.spacing = 8
        stack.addArrangedSubview(primaryGlass)
        stack.addArrangedSubview(filterGlass)
        addSubview(stack)

        let safe = safeAreaLayoutGuide
        stackLeadingConstraint = stack.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12)

        NSLayoutConstraint.activate([
            primaryGlass.heightAnchor.constraint(equalToConstant: 40),
            primaryControl.leadingAnchor.constraint(equalTo: primaryGlass.contentView.leadingAnchor),
            primaryControl.trailingAnchor.constraint(equalTo: primaryGlass.contentView.trailingAnchor),
            primaryControl.topAnchor.constraint(equalTo: primaryGlass.contentView.topAnchor),
            primaryControl.bottomAnchor.constraint(equalTo: primaryGlass.contentView.bottomAnchor),

            filterGlass.heightAnchor.constraint(equalToConstant: 38),
            filterControl.leadingAnchor.constraint(equalTo: filterGlass.contentView.leadingAnchor),
            filterControl.trailingAnchor.constraint(equalTo: filterGlass.contentView.trailingAnchor),
            filterControl.topAnchor.constraint(equalTo: filterGlass.contentView.topAnchor),
            filterControl.bottomAnchor.constraint(equalTo: filterGlass.contentView.bottomAnchor),

            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            stack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            stackLeadingConstraint,
            stack.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
        ])
        updateAxis()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stackLeadingConstraint.constant = max(12, railInset + 8)
        updateAxis()
    }

    private func updateAxis() {
        let compact = bounds.width < 600 || UIDevice.current.userInterfaceIdiom == .phone
        let targetAxis: NSLayoutConstraint.Axis = compact ? .vertical : .horizontal
        if stack.axis != targetAxis {
            stack.axis = targetAxis
            stack.spacing = compact ? 6 : 10
        }
    }

    private func apply(_ args: [String: Any]) {
        suppressEvents = true
        defer { suppressEvents = false }

        let tabs = args["tabs"] as? [String] ?? []
        let tabIndex = args["tabIndex"] as? Int ?? 0
        let filters = args["filters"] as? [String] ?? []
        let filterIndex = args["filterIndex"] as? Int ?? 0

        syncSegments(of: primaryControl, titles: tabs, selected: tabIndex)
        if filters.isEmpty {
            filterGlass.isHidden = true
        } else {
            filterGlass.isHidden = false
            syncSegments(of: filterControl, titles: filters, selected: filterIndex)
        }

        if !hasConfigured && !tabs.isEmpty {
            hasConfigured = true
            onConfigured?()
        }
    }

    private func syncSegments(of control: UISegmentedControl, titles: [String], selected: Int) {
        let current = (0..<control.numberOfSegments).compactMap { control.titleForSegment(at: $0) }
        if current != titles {
            control.removeAllSegments()
            for (idx, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: idx, animated: false)
            }
        }
        if !titles.isEmpty {
            let clamped = min(max(0, selected), titles.count - 1)
            if control.selectedSegmentIndex != clamped {
                control.selectedSegmentIndex = clamped
            }
        }
    }

    @objc private func handlePrimaryChanged() {
        guard !suppressEvents else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        channel.invokeMethod("selectTab", arguments: primaryControl.selectedSegmentIndex)
    }

    @objc private func handleFilterChanged() {
        guard !suppressEvents else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        channel.invokeMethod("selectFilter", arguments: filterControl.selectedSegmentIndex)
    }
}
