import Flutter
import SwiftUI
import UIKit

/// Native iOS 27 Liquid Glass header, pull-down filter menus, and SwiftUI filter/date
/// sheets for the Search Results screen (`pixez/searchResultChrome`).
///
/// Replaces all legacy multi-SDK Flutter filter pills, `CupertinoActionSheet` popups,
/// Material `showDateRangePicker`, and mixed Material/Cupertino bottom sheets with
/// genuine UIKit `UIGlassEffect` / `UIButton.Configuration.glass()` / `UIMenu` and
/// SwiftUI `Form` + `Picker` + `DatePicker` + `Toggle` sheets.
final class SearchResultChromeOverlay: UIView {

    struct OptionItem: Decodable, Equatable, Identifiable {
        let key: String
        let label: String
        let previewOnly: Bool?
        var id: String { key }
    }

    struct StarOption: Decodable, Equatable, Identifiable {
        let value: Int
        let label: String
        var id: Int { value }
    }

    struct StatePayload: Decodable, Equatable {
        let sessionId: Int
        let word: String
        let tabIndex: Int
        let tabLabels: [String]
        let isPremium: Bool
        let sort: String
        let searchTarget: String
        let ugoiraFilter: Int
        let starValue: Int
        let datePreset: String
        let startDateMs: Int64?
        let endDateMs: Int64?
        let searchAIType: Int
        let rememberSelection: Bool
        let sortOptions: [OptionItem]
        let targetOptions: [OptionItem]
        let ugoiraLabels: [String]
        let starOptions: [StarOption]
        let dateOptions: [OptionItem]
        let labels: Labels

        struct Labels: Decodable, Equatable {
            let filterTitle: String
            let filterSheetTitle: String
            let sortSection: String
            let targetSection: String
            let ugoiraSection: String
            let bookmarkSection: String
            let dateSection: String
            let preferencesSection: String
            let aiToggle: String
            let rememberToggle: String
            let reset: String
            let apply: String
            let cancel: String
            let done: String
            let customDateTitle: String
            let startDate: String
            let endDate: String
            let previewBadge: String
        }

        var activeFilterCount: Int {
            var c = 0
            if sort != "date_desc" { c += 1 }
            if searchTarget != "partial_match_for_tags" { c += 1 }
            if ugoiraFilter != 0 { c += 1 }
            if searchAIType != 0 { c += 1 }
            if starValue > 0 { c += 1 }
            if datePreset != "none" || startDateMs != nil { c += 1 }
            return c
        }
    }

    private let channel: FlutterMethodChannel
    private var state: StatePayload?
    private var activeSessionId: Int?
    private var suppressSegmentEvent = false

    // Row 1: Back + Query Pill + Tab Segmented Control
    private let topRow = UIView()
    private let backButton = UIButton(type: .system)
    private let queryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let queryButton = UIButton(type: .custom)
    private let queryIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private let queryLabel = UILabel()
    private let tabGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let tabControl = UISegmentedControl()

    // Row 2: Liquid Glass Filter Pills + Native UIMenus
    private let filterScrollView = UIScrollView()
    private let filterStack = UIStackView()
    private let filterSheetButton = UIButton(type: .system)
    private let sortMenuButton = UIButton(type: .system)
    private let starMenuButton = UIButton(type: .system)
    private let dateMenuButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)

    var onVisibilityChanged: ((Bool) -> Void)?
    var onEditQuery: ((String) -> Void)?

    var isChromeActive: Bool {
        activeSessionId != nil && !isHidden
    }

    init(messenger: FlutterBinaryMessenger) {
        self.channel = FlutterMethodChannel(name: "pixez/searchResultChrome", binaryMessenger: messenger)
        super.init(frame: .zero)
        isHidden = true
        buildHierarchy()
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            self.handle(call, result: result)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        channel.setMethodCallHandler(nil)
    }

    // Pass touches outside our floating glass controls straight through to Flutter's scroll view.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01 else { return false }
        let interactiveViews: [UIView] = [topRow, filterScrollView]
        for container in interactiveViews where !container.isHidden && container.alpha > 0.01 {
            let local = convert(point, to: container)
            if container.bounds.contains(local) {
                return true
            }
        }
        return false
    }

    // MARK: - Channel Handling

    private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
        switch call.method {
        case "update":
            guard let dict = call.arguments as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(StatePayload.self, from: data) else {
                result(FlutterError(code: "invalid_search_chrome", message: nil, details: nil))
                return
            }
            activeSessionId = decoded.sessionId
            state = decoded
            apply(decoded)
            if isHidden {
                isHidden = false
                onVisibilityChanged?(true)
            }
            result(true)

        case "hide":
            let sessionId = call.arguments as? Int
            if sessionId == nil || sessionId == activeSessionId {
                isHidden = true
                onVisibilityChanged?(false)
            }
            result(nil)

        case "clear":
            let sessionId = call.arguments as? Int
            if sessionId == nil || sessionId == activeSessionId {
                activeSessionId = nil
                state = nil
                isHidden = true
                onVisibilityChanged?(false)
            }
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - View Hierarchy

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false

        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.backgroundColor = .clear
        addSubview(topRow)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.accessibilityLabel = "返回"
        backButton.addTarget(self, action: #selector(handleBackTap), for: .touchUpInside)

        queryGlass.translatesAutoresizingMaskIntoConstraints = false
        queryGlass.cornerConfiguration = .capsule()

        queryIcon.tintColor = .secondaryLabel
        queryIcon.contentMode = .scaleAspectFit
        queryIcon.isUserInteractionEnabled = false
        queryIcon.translatesAutoresizingMaskIntoConstraints = false

        queryLabel.font = .systemFont(ofSize: 15, weight: .medium)
        queryLabel.textColor = .label
        queryLabel.numberOfLines = 1
        queryLabel.lineBreakMode = .byTruncatingTail
        queryLabel.isUserInteractionEnabled = false
        queryLabel.translatesAutoresizingMaskIntoConstraints = false

        queryButton.backgroundColor = .clear
        queryButton.translatesAutoresizingMaskIntoConstraints = false
        queryButton.addTarget(self, action: #selector(handleQueryTap), for: .touchUpInside)

        queryGlass.contentView.addSubview(queryIcon)
        queryGlass.contentView.addSubview(queryLabel)
        queryGlass.contentView.addSubview(queryButton)

        tabGlass.translatesAutoresizingMaskIntoConstraints = false
        tabGlass.cornerConfiguration = .capsule()
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        tabControl.apportionsSegmentWidthsByContent = false
        tabControl.addTarget(self, action: #selector(handleTabChanged), for: .valueChanged)
        tabGlass.contentView.addSubview(tabControl)

        topRow.addSubview(backButton)
        topRow.addSubview(queryGlass)
        topRow.addSubview(tabGlass)

        // Row 2: Horizontal scrolling Liquid Glass filter buttons
        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.showsHorizontalScrollIndicator = false
        filterScrollView.showsVerticalScrollIndicator = false
        filterScrollView.alwaysBounceHorizontal = true
        filterScrollView.alwaysBounceVertical = false
        filterScrollView.clipsToBounds = false
        addSubview(filterScrollView)

        filterStack.axis = .horizontal
        filterStack.alignment = .center
        filterStack.spacing = 8
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.addSubview(filterStack)

        filterSheetButton.addTarget(self, action: #selector(handleOpenFilterSheet), for: .touchUpInside)
        sortMenuButton.showsMenuAsPrimaryAction = true
        starMenuButton.showsMenuAsPrimaryAction = true
        dateMenuButton.showsMenuAsPrimaryAction = true
        resetButton.addTarget(self, action: #selector(handleResetTap), for: .touchUpInside)

        [filterSheetButton, sortMenuButton, starMenuButton, dateMenuButton, resetButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            $0.setContentHuggingPriority(.required, for: .horizontal)
            $0.setContentCompressionResistancePriority(.required, for: .horizontal)
            $0.heightAnchor.constraint(equalToConstant: 36).isActive = true
            filterStack.addArrangedSubview($0)
        }

        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topRow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topRow.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topRow.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            queryGlass.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            queryGlass.trailingAnchor.constraint(equalTo: tabGlass.leadingAnchor, constant: -8),
            queryGlass.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            queryGlass.heightAnchor.constraint(equalToConstant: 42),

            queryIcon.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor, constant: 14),
            queryIcon.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            queryIcon.widthAnchor.constraint(equalToConstant: 16),
            queryIcon.heightAnchor.constraint(equalToConstant: 16),

            queryLabel.leadingAnchor.constraint(equalTo: queryIcon.trailingAnchor, constant: 8),
            queryLabel.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor, constant: -12),
            queryLabel.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),

            queryButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            queryButton.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor),
            queryButton.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor),
            queryButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            tabGlass.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            tabGlass.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            tabGlass.widthAnchor.constraint(equalToConstant: UIDevice.current.userInterfaceIdiom == .pad ? 148 : 122),
            tabGlass.heightAnchor.constraint(equalToConstant: 40),
            tabControl.leadingAnchor.constraint(equalTo: tabGlass.contentView.leadingAnchor),
            tabControl.trailingAnchor.constraint(equalTo: tabGlass.contentView.trailingAnchor),
            tabControl.topAnchor.constraint(equalTo: tabGlass.contentView.topAnchor),
            tabControl.bottomAnchor.constraint(equalTo: tabGlass.contentView.bottomAnchor),

            filterScrollView.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 8),
            filterScrollView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            filterScrollView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            filterScrollView.heightAnchor.constraint(equalToConstant: 40),

            filterStack.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            filterStack.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor, constant: -12),
            filterStack.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterStack.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            filterStack.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    // MARK: - State Application

    private func apply(_ s: StatePayload) {
        queryLabel.text = s.word
        queryButton.accessibilityLabel = s.word

        suppressSegmentEvent = true
        let currentTitles = (0..<tabControl.numberOfSegments).compactMap { tabControl.titleForSegment(at: $0) }
        if currentTitles != s.tabLabels {
            tabControl.removeAllSegments()
            for (idx, title) in s.tabLabels.enumerated() {
                tabControl.insertSegment(withTitle: title, at: idx, animated: false)
            }
        }
        if !s.tabLabels.isEmpty {
            let clamped = min(max(0, s.tabIndex), s.tabLabels.count - 1)
            if tabControl.selectedSegmentIndex != clamped {
                tabControl.selectedSegmentIndex = clamped
            }
        }
        suppressSegmentEvent = false

        filterScrollView.isHidden = (s.tabIndex != 0)
        guard s.tabIndex == 0 else { return }

        let activeCount = s.activeFilterCount
        configurePillButton(
            filterSheetButton,
            title: activeCount > 0 ? "\(s.labels.filterTitle) · \(activeCount)" : s.labels.filterTitle,
            symbol: "slider.horizontal.3",
            active: activeCount > 0,
            prominent: activeCount > 0,
            showChevron: false
        )

        let sortLabel = s.sortOptions.first(where: { $0.key == s.sort })?.label ?? s.labels.sortSection
        let sortActive = s.sort != "date_desc"
        configurePillButton(
            sortMenuButton,
            title: sortLabel,
            symbol: "arrow.up.arrow.down",
            active: sortActive,
            prominent: false,
            showChevron: true
        )
        sortMenuButton.menu = makeSortMenu(for: s)

        let starActive = s.starValue > 0
        let starTitle = starActive ? "\(s.starValue)+" : s.labels.bookmarkSection
        configurePillButton(
            starMenuButton,
            title: starTitle,
            symbol: "heart",
            active: starActive,
            prominent: false,
            showChevron: true
        )
        starMenuButton.menu = makeStarMenu(for: s)

        let dateActive = s.datePreset != "none" || s.startDateMs != nil
        let dateTitle: String
        if s.datePreset == "custom", let startMs = s.startDateMs, let endMs = s.endDateMs {
            dateTitle = Self.formatShortRange(startMs: startMs, endMs: endMs)
        } else if dateActive {
            dateTitle = s.dateOptions.first(where: { $0.key == s.datePreset })?.label ?? s.labels.dateSection
        } else {
            dateTitle = s.labels.dateSection
        }
        configurePillButton(
            dateMenuButton,
            title: dateTitle,
            symbol: "calendar",
            active: dateActive,
            prominent: false,
            showChevron: true
        )
        dateMenuButton.menu = makeDateMenu(for: s)

        resetButton.isHidden = activeCount == 0
        if activeCount > 0 {
            configurePillButton(
                resetButton,
                title: s.labels.reset,
                symbol: "arrow.counterclockwise",
                active: false,
                prominent: false,
                showChevron: false
            )
        }
    }

    private func configurePillButton(
        _ button: UIButton,
        title: String,
        symbol: String,
        active: Bool,
        prominent: Bool,
        showChevron: Bool
    ) {
        var cfg = prominent ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        if prominent {
            cfg.baseBackgroundColor = tintColor ?? .systemBlue
            cfg.baseForegroundColor = .white
        } else if active {
            cfg.baseForegroundColor = tintColor ?? .systemBlue
        } else {
            cfg.baseForegroundColor = .label
        }
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        cfg.imagePadding = 5
        let font = UIFont.systemFont(ofSize: 13.5, weight: active ? .semibold : .medium)
        let fgColor: UIColor = prominent ? .white : (active ? (tintColor ?? .systemBlue) : .label)
        if showChevron {
            let attr = NSMutableAttributedString(
                string: title + " ",
                attributes: [.font: font, .foregroundColor: fgColor]
            )
            let chevConfig = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            if let chevImg = UIImage(systemName: "chevron.down", withConfiguration: chevConfig)?
                .withTintColor(fgColor.withAlphaComponent(0.75), renderingMode: .alwaysOriginal) {
                let attachment = NSTextAttachment(image: chevImg)
                attachment.bounds = CGRect(x: 0, y: -0.5, width: chevImg.size.width, height: chevImg.size.height)
                attr.append(NSAttributedString(attachment: attachment))
            }
            cfg.attributedTitle = AttributedString(attr)
        } else {
            cfg.title = title
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = font
                return out
            }
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        button.configuration = cfg
    }

    // MARK: - Native iOS 27 Pull-Down UIMenus

    private func makeSortMenu(for s: StatePayload) -> UIMenu {
        let actions = s.sortOptions.map { opt -> UIAction in
            let action = UIAction(
                title: opt.label,
                subtitle: opt.previewOnly == true ? s.labels.previewBadge : nil,
                state: s.sort == opt.key ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                if opt.previewOnly == true {
                    self.channel.invokeMethod("popularPreview", arguments: ["sessionId": s.sessionId])
                    return
                }
                self.sendFilterUpdate(sessionId: s.sessionId, changes: ["sort": opt.key])
            }
            return action
        }
        return UIMenu(title: s.labels.sortSection, options: .singleSelection, children: actions)
    }

    private func makeStarMenu(for s: StatePayload) -> UIMenu {
        let actions = s.starOptions.map { opt -> UIAction in
            UIAction(
                title: opt.label,
                state: s.starValue == opt.value ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                self.sendFilterUpdate(sessionId: s.sessionId, changes: ["starValue": opt.value])
            }
        }
        return UIMenu(title: s.labels.bookmarkSection, options: .singleSelection, children: actions)
    }

    private func makeDateMenu(for s: StatePayload) -> UIMenu {
        let presetOptions = s.dateOptions.filter { $0.key != "custom" }
        let presetActions = presetOptions.map { opt -> UIAction in
            UIAction(
                title: opt.label,
                state: (s.datePreset == opt.key && (opt.key != "none" || s.startDateMs == nil)) ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                self.sendFilterUpdate(sessionId: s.sessionId, changes: ["datePreset": opt.key])
            }
        }
        let customLabel = s.dateOptions.first(where: { $0.key == "custom" })?.label ?? s.labels.customDateTitle
        let customAction = UIAction(
            title: customLabel,
            image: UIImage(systemName: "calendar.badge.plus"),
            state: s.datePreset == "custom" ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            self.presentDateRangeSheet(for: s)
        }
        let customGroup = UIMenu(options: .displayInline, children: [customAction])
        return UIMenu(title: s.labels.dateSection, children: presetActions + [customGroup])
    }

    private static func formatShortRange(startMs: Int64, endMs: Int64) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM/dd"
        let s = Date(timeIntervalSince1970: TimeInterval(startMs) / 1000.0)
        let e = Date(timeIntervalSince1970: TimeInterval(endMs) / 1000.0)
        return "\(fmt.string(from: s))–\(fmt.string(from: e))"
    }

    // MARK: - Actions & Native SwiftUI Sheets

    @objc private func handleBackTap() {
        guard let sid = activeSessionId else { return }
        channel.invokeMethod("back", arguments: ["sessionId": sid])
    }

    @objc private func handleQueryTap() {
        guard let sid = activeSessionId else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        let currentWord = state?.word ?? ""
        if let onEditQuery {
            // Pop Flutter ResultPage and activate our native Liquid Glass SearchViewController
            // instead of pushing the legacy Material SearchSuggestionPage.
            channel.invokeMethod("back", arguments: ["sessionId": sid])
            onEditQuery(currentWord)
        } else {
            channel.invokeMethod("editQuery", arguments: ["sessionId": sid])
        }
    }

    @objc private func handleTabChanged() {
        guard !suppressSegmentEvent, let sid = activeSessionId else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        channel.invokeMethod("selectTab", arguments: ["sessionId": sid, "index": tabControl.selectedSegmentIndex])
    }

    @objc private func handleResetTap() {
        guard let sid = activeSessionId else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        channel.invokeMethod("resetFilters", arguments: ["sessionId": sid])
    }

    @objc private func handleOpenFilterSheet() {
        guard let s = state, let presenter = AppRootCoordinator.visibleViewController() else { return }
        UISelectionFeedbackGenerator().selectionChanged()

        let sheetView = SearchFilterSheetView(
            initialState: s,
            onApply: { [weak self] payload in
                self?.channel.invokeMethod("applyFilters", arguments: payload)
            },
            onPopularPreview: { [weak self] in
                self?.channel.invokeMethod("popularPreview", arguments: ["sessionId": s.sessionId])
            }
        )
        let hosting = UIHostingController(rootView: sheetView)
        if UIDevice.current.userInterfaceIdiom == .pad {
            hosting.modalPresentationStyle = .formSheet
            hosting.preferredContentSize = CGSize(width: 500, height: 640)
        } else {
            hosting.modalPresentationStyle = .pageSheet
            if let sheet = hosting.sheetPresentationController {
                sheet.detents = [.large(), .medium()]
                sheet.prefersGrabberVisible = true
            }
        }
        presenter.present(hosting, animated: true)
    }

    private func presentDateRangeSheet(for s: StatePayload) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let now = Date()
        let start = s.startDateMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) }
            ?? Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let end = s.endDateMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) } ?? now

        let sheetView = SearchDateRangeSheetView(
            title: s.labels.customDateTitle,
            startLabel: s.labels.startDate,
            endLabel: s.labels.endDate,
            cancelLabel: s.labels.cancel,
            doneLabel: s.labels.done,
            initialStart: start,
            initialEnd: end
        ) { [weak self] pickedStart, pickedEnd in
            guard let self else { return }
            self.sendFilterUpdate(sessionId: s.sessionId, changes: [
                "datePreset": "custom",
                "startDateMs": Int64(pickedStart.timeIntervalSince1970 * 1000.0),
                "endDateMs": Int64(pickedEnd.timeIntervalSince1970 * 1000.0),
            ])
        }
        let hosting = UIHostingController(rootView: sheetView)
        if UIDevice.current.userInterfaceIdiom == .pad {
            hosting.modalPresentationStyle = .formSheet
            hosting.preferredContentSize = CGSize(width: 440, height: 420)
        } else {
            hosting.modalPresentationStyle = .pageSheet
            if let sheet = hosting.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
        }
        presenter.present(hosting, animated: true)
    }

    private func sendFilterUpdate(sessionId: Int, changes: [String: Any]) {
        var args = changes
        args["sessionId"] = sessionId
        channel.invokeMethod("applyFilters", arguments: args)
    }
}

// MARK: - 100% Native iOS 27 SwiftUI Filter & Sort Sheet

private struct SearchFilterSheetView: View {
    let initialState: SearchResultChromeOverlay.StatePayload
    let onApply: ([String: Any]) -> Void
    let onPopularPreview: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var sort: String
    @State private var searchTarget: String
    @State private var ugoiraFilter: Int
    @State private var starValue: Int
    @State private var datePreset: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var showAI: Bool
    @State private var rememberSelection: Bool

    private let minDate = Calendar.current.date(from: DateComponents(year: 2007, month: 8, day: 1)) ?? Date.distantPast

    init(
        initialState: SearchResultChromeOverlay.StatePayload,
        onApply: @escaping ([String: Any]) -> Void,
        onPopularPreview: @escaping () -> Void
    ) {
        self.initialState = initialState
        self.onApply = onApply
        self.onPopularPreview = onPopularPreview
        let now = Date()
        _sort = State(initialValue: initialState.sort)
        _searchTarget = State(initialValue: initialState.searchTarget)
        _ugoiraFilter = State(initialValue: initialState.ugoiraFilter)
        _starValue = State(initialValue: initialState.starValue)
        _datePreset = State(initialValue: initialState.datePreset)
        _startDate = State(
            initialValue: initialState.startDateMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) }
                ?? (Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now)
        )
        _endDate = State(
            initialValue: initialState.endDateMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000.0) } ?? now
        )
        _showAI = State(initialValue: initialState.searchAIType != 1)
        _rememberSelection = State(initialValue: initialState.rememberSelection)
    }

    var body: some View {
        let labels = initialState.labels
        NavigationStack {
            Form {
                Section(labels.sortSection) {
                    Picker(labels.sortSection, selection: $sort) {
                        ForEach(initialState.sortOptions) { opt in
                            if opt.previewOnly == true {
                                Text("\(opt.label) (\(labels.previewBadge))").tag(opt.key)
                            } else {
                                Text(opt.label).tag(opt.key)
                            }
                        }
                    }
                    .pickerStyle(.menu)

                    Picker(labels.targetSection, selection: $searchTarget) {
                        ForEach(initialState.targetOptions) { opt in
                            Text(opt.label).tag(opt.key)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(labels.ugoiraSection) {
                    Picker(labels.ugoiraSection, selection: $ugoiraFilter) {
                        ForEach(Array(initialState.ugoiraLabels.enumerated()), id: \.offset) { idx, title in
                            Text(title).tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                Section(labels.bookmarkSection) {
                    Picker(labels.bookmarkSection, selection: $starValue) {
                        ForEach(initialState.starOptions) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(labels.dateSection) {
                    Picker(labels.dateSection, selection: $datePreset) {
                        ForEach(initialState.dateOptions) { opt in
                            Text(opt.label).tag(opt.key)
                        }
                    }
                    .pickerStyle(.menu)

                    if datePreset == "custom" {
                        DatePicker(
                            labels.startDate,
                            selection: $startDate,
                            in: minDate...endDate,
                            displayedComponents: .date
                        )
                        DatePicker(
                            labels.endDate,
                            selection: $endDate,
                            in: startDate...Date(),
                            displayedComponents: .date
                        )
                    }
                }

                Section(labels.preferencesSection) {
                    Toggle(labels.aiToggle, isOn: $showAI)
                    Toggle(labels.rememberToggle, isOn: $rememberSelection)
                }
            }
            .navigationTitle(labels.filterSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(labels.reset) {
                        sort = "date_desc"
                        searchTarget = "partial_match_for_tags"
                        ugoiraFilter = 0
                        starValue = 0
                        datePreset = "none"
                        showAI = true
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(labels.apply) {
                        let selectedSortOption = initialState.sortOptions.first(where: { $0.key == sort })
                        if selectedSortOption?.previewOnly == true {
                            dismiss()
                            onPopularPreview()
                            return
                        }
                        var payload: [String: Any] = [
                            "sessionId": initialState.sessionId,
                            "sort": sort,
                            "searchTarget": searchTarget,
                            "ugoiraFilter": ugoiraFilter,
                            "starValue": starValue,
                            "datePreset": datePreset,
                            "searchAIType": showAI ? 0 : 1,
                            "rememberSelection": rememberSelection,
                        ]
                        if datePreset == "custom" {
                            payload["startDateMs"] = Int64(startDate.timeIntervalSince1970 * 1000.0)
                            payload["endDateMs"] = Int64(endDate.timeIntervalSince1970 * 1000.0)
                        }
                        dismiss()
                        onApply(payload)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - 100% Native iOS 27 SwiftUI Custom Date Range Sheet

private struct SearchDateRangeSheetView: View {
    let title: String
    let startLabel: String
    let endLabel: String
    let cancelLabel: String
    let doneLabel: String
    let onConfirm: (Date, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    @State private var endDate: Date

    private let minDate = Calendar.current.date(from: DateComponents(year: 2007, month: 8, day: 1)) ?? Date.distantPast

    init(
        title: String,
        startLabel: String,
        endLabel: String,
        cancelLabel: String,
        doneLabel: String,
        initialStart: Date,
        initialEnd: Date,
        onConfirm: @escaping (Date, Date) -> Void
    ) {
        self.title = title
        self.startLabel = startLabel
        self.endLabel = endLabel
        self.cancelLabel = cancelLabel
        self.doneLabel = doneLabel
        self.onConfirm = onConfirm
        let safeEnd = min(Date(), max(minDate, initialEnd))
        let safeStart = min(safeEnd, max(minDate, initialStart))
        _startDate = State(initialValue: safeStart)
        _endDate = State(initialValue: safeEnd)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        startLabel,
                        selection: $startDate,
                        in: minDate...endDate,
                        displayedComponents: .date
                    )
                    DatePicker(
                        endLabel,
                        selection: $endDate,
                        in: startDate...Date(),
                        displayedComponents: .date
                    )
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancelLabel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(doneLabel) {
                        dismiss()
                        onConfirm(startDate, endDate)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
